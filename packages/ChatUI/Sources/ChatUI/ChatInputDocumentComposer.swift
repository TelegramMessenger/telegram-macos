import Foundation
import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import InputView
import RichTextEditorCore
import RichTextEditorViews
import Postbox
import ColorPalette
import TelegramMedia
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMediaUtils
import TelegramMediaResources
import InAppSettings
import Localization
import MessageUtils
import FoundationUtils
import ChatHistoryModel
import AlertsUI
import InputTextView
import InlineStickerLayer
import AppAnalytics
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomUI

protocol ChatInputAccessoryPart: AnyObject {
    var nodeReady: Promise<Bool> { get }
    var size: NSSize { get }
    func update(with state: ChatPresentationInterfaceState, context: any AccountContextProtocol, animated: Bool)
    func measureSize(_ width: CGFloat)
    func isVisibility() -> Bool
    func updateLayout(_ size: NSSize, transition: ContainedViewLayoutTransition)
    func updateLocalizationAndTheme(theme: PresentationTheme)
}

extension ChatInputAccessoryProvider: ChatInputAccessoryPart {}

protocol ChatInputComposing: AnyObject {
    var chatInteraction: ChatInteraction { get }
    var accessoryPart: any ChatInputAccessoryPart { get }
    var sendControl: any ChatInputSendControlling { get }
    var textView: UITextView { get }
    var textFieldContainer: View { get }
    var pluginAccessoryView: NSView? { get set }
    var attachGhost: LiquidGlassView? { get set }
    var textGhost: LiquidGlassView? { get set }
    var voiceGhost: LiquidGlassView? { get set }
    var botMenuGhost: LiquidGlassView? { get set }
    var keyboardGhost: LiquidGlassView? { get set }
    var rootGlass: ChatInputRootGlassLoomHost? { get }
    var inputRowGlassContainer: (NSView & GlassEffectContainer)? { get }
    var markupScroll: ScrollView? { get }
    var bottomHeight: CGFloat { get set }
    var chatState: ChatState { get }
    var hasChips: Bool { get }
    var hasStagedFiles: Bool { get }
    var hidesChipControls: Bool { get set }
    var isSendButtonInField: Bool { get }
    var isTranscribing: Bool { get set }
    var springsFieldMerge: Bool { get set }
    var aiRewriteHeightFloor: CGFloat { get set }
    var dictationHeight: ChatDictationHeightHold { get set }
    var glassSlotsOverride: (() -> ChatInputGlassSlots?)? { get set }
    var openRichEditor: (() -> Void)? { get set }
    var sendRichDraft: (() -> Void)? { get set }
    var richDraftHeightChanged: (() -> Void)? { get set }
    var richDraftContentChanged: (() -> Void)? { get set }
    var stagedFilesChanged: (() -> Void)? { get set }
    var richDraftPreview: RichTextDraftPreviewView? { get }
    var isHidden: Bool { get set }
    var superview: NSView? { get }
    var contentHidden: Bool { get set }
    var fieldHidden: Bool { get set }
    var contentOriginY: CGFloat { get }
    var fieldFrame: NSRect { get }
    func setContentOpacity(_ value: CGFloat, animated: Bool)
    func resetContentOpacity()
    func animateAppear(from: CGFloat, duration: Double, timingFunction: CAMediaTimingFunctionName)
    func morphFadeIn(duration: Double)
    func morphFadeOut(duration: Double, fadeOut: Double, completion: @escaping () -> Void)
    func clearMorphFade()
    func setFrame(_ frame: NSRect, transition: ContainedViewLayoutTransition)
    func mountContent(_ view: NSView)
    func updateExpandImage(_ theme: TelegramPresentationTheme)
    func contentHeight(for width: CGFloat) -> CGFloat
    @discardableResult
    func setRichDraft(_ instantPage: InstantPage?, theme: TelegramPresentationTheme) -> Bool
    func updateLayout(transition: ContainedViewLayoutTransition)
    func glassSlots(of panel: ChatInputGlassMorphing, visible: Bool) -> ChatInputGlassSlots?
    func visibleGlassSlots() -> ChatInputGlassSlots?
    func startGlass(at slots: ChatInputGlassSlots)
}

extension ChatInputDocumentLayout {
    static let order = ["keyboard", "botmenu", "attach", "ai", "field", "accessory", "sendas", "text", "fieldbuttons", "chips", "staged", "expand", "send"]
    static func keyboardStart(previous: NSRect?, next: NSRect, animated: Bool, grown: CGFloat = 0) -> NSRect? {
        guard animated, let previous, previous.height <= 0, next.height > 0 else { return nil }
        return previous.offsetBy(dx: 0, dy: grown)
    }

    static func root(_ g: ChatInputRootLoomLayout.Input) -> ChatInputRootLoomLayout.Frames {
        func slot(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
            NSRect(x: x, y: y, width: max(0, w), height: max(0, h))
        }
        let kgh = max(0, g.bottomHeight - g.glassBottomMargin)
        let kgy = g.keyboardShown ? g.glassBottomMargin : -kgh
        let kx = g.keyboardSide
        let kw = g.width - g.keyboardSide * 2
        let ki = g.keyboardInset
        let inset = kgh > ki * 2
        let contentY = (g.keyboardShown ? g.bottomHeight : 0) + g.inputBottomInset
        let leftInset = g.botMenu.map { $0.pill.width + g.gap } ?? 0
        let attachX = leftInset + g.edge
        let containerX = g.hasChips ? attachX : attachX + g.attachSize.width + g.gap
        let outside = g.hasChips || g.inField ? 0 : g.gap + g.sendSize.width
        let containerW = g.width - g.edge - outside - containerX
        let pinned = g.hasChips || g.inField
        let sendX = pinned ? containerX + containerW - g.fieldInset - g.sendSize.width : g.width - g.edge - g.sendSize.width
        let sendY = g.hasChips ? contentY + (g.chipsHeight - g.sendSize.height) / 2 : contentY
        let voiceY = pinned ? sendY + g.sendSize.height / 2 - g.fieldHeight / 2 : sendY
        let voiceH = pinned ? g.fieldHeight : g.sendSize.height
        return ChatInputRootLoomLayout.Frames(
            keyboardGlass: slot(kx, kgy, kw, kgh),
            bottom: slot(kx + ki, inset ? kgy + ki : kgy, kw - ki * 2, inset ? kgh - ki * 2 : 0),
            content: slot(0, contentY, g.width, g.contentHeight),
            botMenu: g.botMenu.map { slot(g.edge - $0.pill.minX, 0, $0.size.width, $0.size.height) },
            attach: slot(attachX, 0, g.attachSize.width, g.attachSize.height),
            field: slot(containerX, contentY, containerW, g.contentHeight),
            send: slot(sendX, sendY, g.sendSize.width, g.sendSize.height),
            attachGlass: g.hasChips ? nil : slot(attachX, contentY, g.attachSize.width, g.attachSize.height),
            textGlass: slot(containerX, contentY, containerW, g.contentHeight),
            voiceGlass: !g.hasChips || g.inField ? slot(sendX, voiceY, g.sendSize.width, voiceH) : nil,
            botMenuGlass: g.botMenu.map { slot(g.edge, contentY + $0.pill.minY, $0.pill.width, $0.pill.height) },
            keyboardGhost: slot(kx, kgy, kw, kgh)
        )
    }

    struct Field: Equatable {
        var width: CGFloat
        var contentWidth: CGFloat
        var contentHeight: CGFloat
        var textSize: NSSize
        var accessorySize: NSSize
        var accessoryShown: Bool
        var replyAccessoryHeight: CGFloat
        var accessoryHeight: CGFloat
        var staged: Bool
        var sendAs: Bool
        var richDraftHeight: CGFloat?
        var richDraftSlot: CGFloat
        var expand: NSSize?
        var entertainment: NSSize
        var hasChips: Bool
        var inField: Bool
        var sendSize: NSSize
    }

    struct FieldFrames: Equatable {
        var accessory: NSRect
        var staged: NSRect?
        var sendAs: NSRect
        var text: NSRect
        var preview: NSRect?
        var expand: NSRect?
        var chips: NSRect?
        var actions: NSRect
    }

    static func field(_ f: Field) -> FieldFrames {
        let accessory = NSMakeRect(5, f.accessoryShown ? 5 : -f.accessorySize.height, f.width - 8, f.accessorySize.height)
        let staged = f.staged ? NSMakeRect(2, f.replyAccessoryHeight, f.width - 4, ChatInputStagedFilesView.height) : nil
        let textY = f.accessoryHeight
        let sendAs = NSMakeRect(3, textY + f.textSize.height - 34 - 3, 34, 34)
        let textLeftInset: CGFloat = 12 + (f.sendAs ? 34 + 3 : 0)
        let text = NSMakeRect(textLeftInset, textY, f.textSize.width, f.textSize.height)
        let preview = f.richDraftHeight.map { height in
            NSMakeRect(textLeftInset, textY + (f.richDraftSlot - height) / 2, f.textSize.width, height)
        }
        var expand: NSRect?
        if let bs = f.expand {
            let sendColumnMidX = f.width - ChatInputSendModel.fieldInset - f.sendSize.width / 2
            let stackedY = f.accessoryHeight + 8
            if f.richDraftHeight != nil, f.inField, stackedY + bs.height > f.contentHeight - f.sendSize.height {
                let slot = f.entertainment
                expand = NSMakeRect(f.contentWidth - (slot.width + bs.width) / 2, f.contentHeight - (slot.height + bs.height) / 2, bs.width, bs.height)
            } else {
                expand = NSMakeRect(sendColumnMidX - bs.width / 2, stackedY, bs.width, bs.height)
            }
        }
        let chips = f.hasChips ? NSMakeRect(4, textY + f.textSize.height, f.contentWidth - 8 - f.sendSize.width - ChatInputSendModel.fieldInset, ChatInputChipsView.height) : nil
        let actions = f.hasChips ? NSMakeRect(0, textY + f.textSize.height + (ChatInputChipsView.height - 40) / 2, f.contentWidth - 4 - f.sendSize.width - ChatInputSendModel.fieldInset, 40) : NSMakeRect(0, textY, f.contentWidth, f.textSize.height)
        return FieldFrames(accessory: accessory, staged: staged, sendAs: sendAs, text: text, preview: preview, expand: expand, chips: chips, actions: actions)
    }

    struct Visibility: Equatable {
        var hidden = false
        var contentHidden = false
        var contentOpacity: Double = 1
        var contentFade: ChatInputDocumentMotion?
        var fieldHidden = false
        var attachHidden = false
        var sendHidden = false
        var actionsHidden = false
        var chipsHidden = false
        var opacity: Double = 1
        var fade: ChatInputDocumentMotion?
        var from: Double?
        var chipsFrom: Double?
        var chipsFade: ChatInputDocumentMotion?
    }

    struct Extras: Equatable {
        var showAi = false
        var accessoryShown = true
        var glassCanvas: NSRect?
        var keyboardHeight: CGFloat?
        var accessoryStart: NSRect?
        var keyboardStart: NSRect?
        var botMenu: NSRect?
        var sendStart: NSRect?
        var sendMotion: ChatInputDocumentMotion?
    }

    static func placements(size: NSSize, root: ChatInputRootLoomLayout.Frames, field: FieldFrames, visibility v: Visibility, extras: Extras) -> [String: ChatInputDocumentPlacement] {
        let height = size.height
        let content = root.content
        let fieldRect = container(root.field, height: height)
        func inField(_ rect: NSRect) -> NSRect {
            rect.offsetBy(dx: fieldRect.minX, dy: fieldRect.minY)
        }
        func make(_ frame: NSRect, clip: NSRect? = nil, radius: CGFloat = 0, hidden: Bool = false, opacity: Double = 1, fade: ChatInputDocumentMotion? = nil, from: Double? = nil) -> ChatInputDocumentPlacement {
            ChatInputDocumentPlacement(frame: frame, clip: clip, radius: radius, hidden: v.hidden || hidden, opacity: v.opacity * opacity, fade: v.fade ?? fade, from: v.from ?? from)
        }
        func fieldPart(_ rect: NSRect, hidden: Bool = false, from: Double? = nil, fade: ChatInputDocumentMotion? = nil) -> ChatInputDocumentPlacement {
            make(inField(rect), clip: fieldRect, radius: 20, hidden: v.fieldHidden || hidden, fade: fade, from: from)
        }
        var result: [String: ChatInputDocumentPlacement] = [:]
        let viewport = container(root.bottom, height: height)
        var keyboard = make(viewport, clip: viewport, radius: 16)
        keyboard.contentHeight = extras.keyboardHeight
        keyboard.start = extras.keyboardStart.map { container($0, height: height) }
        result["keyboard"] = keyboard
        let contentOpacity = v.contentOpacity
        if let botMenu = extras.botMenu {
            result["botmenu"] = make(botMenu, hidden: v.contentHidden, opacity: contentOpacity, fade: v.contentFade)
        } else if let botMenu = root.botMenu {
            result["botmenu"] = make(container(botMenu.offsetBy(dx: content.minX, dy: content.minY), height: height), hidden: v.contentHidden, opacity: contentOpacity, fade: v.contentFade)
        }
        let attachFrame = root.attach.offsetBy(dx: content.minX, dy: content.minY)
        let buttons = ChatInputDocumentLayout.attachButtons(attachFrame, height: height, expanded: extras.showAi)
        result["attach"] = make(buttons.attach, hidden: v.contentHidden || v.attachHidden, opacity: contentOpacity, fade: v.contentFade)
        result["ai"] = make(buttons.ai, hidden: v.contentHidden || v.attachHidden, opacity: contentOpacity, fade: v.contentFade)
        result["field"] = make(fieldRect, clip: fieldRect, radius: 20, hidden: v.fieldHidden)
        var accessory = fieldPart(field.accessory)
        accessory.start = extras.accessoryStart.map(inField)
        accessory.opacity *= extras.accessoryShown ? 1 : 0
        result["accessory"] = accessory
        if let staged = field.staged {
            result["staged"] = fieldPart(staged)
        }
        result["sendas"] = fieldPart(field.sendAs)
        result["text"] = fieldPart(field.text)
        if let expand = field.expand {
            result["expand"] = fieldPart(expand)
        }
        if let chips = field.chips {
            result["chips"] = fieldPart(chips, hidden: v.chipsHidden, from: v.chipsFrom, fade: v.chipsFade)
        }
        result["fieldbuttons"] = fieldPart(field.actions, hidden: v.actionsHidden, from: v.chipsFrom, fade: v.chipsFade)
        var send = make(container(root.send, height: height), hidden: v.sendHidden)
        send.start = extras.sendStart.map { container($0, height: height) }
        send.motion = extras.sendMotion
        result["send"] = send
        if let canvas = extras.glassCanvas {
            result["glass"] = ChatInputDocumentPlacement(frame: container(canvas, height: height), hidden: v.hidden)
        }
        return result
    }
}

final class ChatInputDocumentExpandButton {
    static let size = NSMakeSize(24, 24)

    let screen: ChatInputPartScreen
    var onTap: (() -> Void)?
    private let images: ChatLoomImageMap
    private var last: Value

    init?(context: any AccountContextProtocol, image: CGImage?) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let images = ChatLoomImageMap(prefix: "chatInputExpand", unique: true)
        let record = Self.record(images: images, image: image)
        weak var owner: ChatInputDocumentExpandButton?
        let libraries = ChatInputButtonsLoomLibrary.expand { owner }
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.iconbutton", bundle: .module), environment: environment, account: nil, frame: NSRect(origin: .zero, size: Self.size), state: ["s": record], libraries: libraries, images: images) else { return nil }
        self.screen = screen
        self.images = images
        self.last = record
        owner = self
    }

    private static func record(images: ChatLoomImageMap, image: CGImage?) -> Value {
        let size = image?.backingSize ?? .zero
        let name = images.name("icon", image)
        images.keep([name])
        return .record(LoomRecord([
            "icon": .string(name),
            "iw": .double(Double(size.width)),
            "ih": .double(Double(size.height)),
            "tap": .bool(true),
            "press": .double(1.03),
            "label": .string(L.voiceOver.commonExpand),
            "role": .string("expand"),
        ]))
    }

    func update(image: CGImage?) {
        let value = Self.record(images: images, image: image)
        guard value != last else { return }
        last = value
        screen.handle("update", [value])
    }
}

final class ChatInputDocumentComposer: ChatInputComposing {
    let chatInteraction: ChatInteraction
    let accessoryPart: any ChatInputAccessoryPart
    let accessoryProvider: ChatInputAccessoryProvider?
    let actions: ChatInputActionsModel
    let sendControl: any ChatInputSendControlling
    let sendProvider: ChatInputSendProvider
    let textView: UITextView
    let attach: ChatInputAttachModel
    private var botMenu: ChatInputBotMenuModel?
    private(set) var sendAs: ChatInputSendAsModel?
    private var botMenuTheme: TelegramPresentationTheme?
    let fieldHost: ChatInputDocumentFieldHost
    let rootGlass: ChatInputRootGlassLoomHost?

    var textFieldContainer: View {
        fieldHost
    }

    var pluginAccessoryView: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let pluginAccessoryView { fieldHost.addSubview(pluginAccessoryView) }
        }
    }
    private let pluginAccessoryHeight: CGFloat = 44

    var attachGhost: LiquidGlassView?
    var textGhost: LiquidGlassView?
    var voiceGhost: LiquidGlassView?
    var botMenuGhost: LiquidGlassView?
    var keyboardGhost: LiquidGlassView?

    var inputRowGlassContainer: (NSView & GlassEffectContainer)? {
        rootGlass?.glassContainerView?.glassContainer
    }

    var markupScroll: ScrollView? {
        nil
    }

    var superview: NSView? {
        nil
    }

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
    var keyboardHeight: CGFloat? {
        didSet {
            guard keyboardHeight != oldValue else { return }
            publish(transition: nil)
        }
    }

    private(set) var richDraftPreview: RichTextDraftPreviewView?
    private var richDraftPreviewHeight: CGFloat = 0
    private var chipsProvider: ChatInputChipsProvider?
    private let chipsDisposable = MetaDisposable()
    private var stagedFilesProvider: ChatInputStagedFilesProvider?
    private let stagedFilesDisposable = MetaDisposable()
    private var expand: ChatInputDocumentExpandButton?
    private var size: NSSize
    private var rootLayout: ChatInputRootLoomLayout?
    private weak var document: ChatInputDocumentHost?
    private weak var root: NSView?
    private var mount: ((NSView) -> Void)?
    private var visibility = ChatInputDocumentLayout.Visibility()
    private var last: (root: ChatInputRootLoomLayout.Frames, field: ChatInputDocumentLayout.FieldFrames, showAi: Bool)?
    private struct PlacementInputs: Equatable {
        let size: NSSize
        let root: ChatInputRootLoomLayout.Frames
        let field: ChatInputDocumentLayout.FieldFrames
        let visibility: ChatInputDocumentLayout.Visibility
        let extras: ChatInputDocumentLayout.Extras
        let overlays: [String: ChatInputDocumentPlacement]
        let overlayOrder: [String]
    }
    private var lastPlacementInputs: PlacementInputs?
    private var morphToken = 0
    private var lastLayoutHeight: CGFloat?
    private var appearToken = 0

    var isHidden: Bool = false {
        didSet {
            guard isHidden != oldValue else { return }
            publish(transition: nil)
        }
    }

    var contentHidden: Bool {
        get { visibility.contentHidden }
        set {
            guard visibility.contentHidden != newValue else { return }
            visibility.contentHidden = newValue
            publish(transition: nil)
        }
    }

    var fieldHidden: Bool {
        get { visibility.fieldHidden }
        set {
            guard visibility.fieldHidden != newValue else { return }
            visibility.fieldHidden = newValue
            publish(transition: nil)
        }
    }

    private func metric(_ key: String, _ fallback: CGFloat) -> CGFloat {
        rootLayout?.metric(key, fallback: fallback) ?? fallback
    }

    var inputBottomInset: CGFloat {
        metric("inputBottomInset", ChatInputView.inputBottomInset)
    }

    var messageGap: CGFloat {
        metric("messageGap", ChatHistoryBottomRowItem.messageInputGap)
    }

    private func useGeometry(of screen: LoomEmbeddedScreen) {
        let layout = ChatInputRootLoomLayout(document: screen.document, trust: screen.trust)
        rootLayout = layout
        textView.interactions.min_height = layout.metric("contentHeight", fallback: 40)
    }

    var contentOriginY: CGFloat {
        last?.root.content.minY ?? ChatInputView.inputBottomInset
    }

    var fieldFrame: NSRect {
        last?.root.field ?? .zero
    }

    var hasChips: Bool {
        chipsProvider != nil
    }

    var chipsHeight: CGFloat {
        chipsProvider != nil ? ChatInputChipsProvider.height : 0
    }

    var hidesChipControls = false {
        didSet {
            guard hidesChipControls != oldValue else { return }
            updateChipControlsVisibility(animated: true)
        }
    }

    private var chipControlsHidden: Bool {
        hidesChipControls && hasChips
    }

    var isSendButtonInField: Bool {
        sendControl.isInField
    }

    var chatState: ChatState {
        chatInteraction.presentation.state
    }

    var hasStagedFiles: Bool {
        stagedFilesProvider != nil
    }

    var accessoryHeight: CGFloat {
        replyAccessoryHeight + stagedFilesHeight + (pluginAccessoryView == nil ? 0 : pluginAccessoryHeight)
    }

    private var replyAccessoryHeight: CGFloat {
        accessoryPart.isVisibility() ? 10 + accessoryPart.size.height : 0
    }

    private var stagedFilesHeight: CGFloat {
        stagedFilesProvider != nil ? ChatInputStagedFilesProvider.height : 0
    }

    private static let sendAppearOffset: CGFloat = 8

    init?(frame frameRect: NSRect, chatInteraction: ChatInteraction, textInteractions: TextView_Interactions) {
        guard let actions = ChatInputActionsModel(chatInteraction: chatInteraction),
              let attach = ChatInputAttachModel(chatInteraction: chatInteraction) else { return nil }
        self.actions = actions
        self.attach = attach
        self.chatInteraction = chatInteraction
        self.size = frameRect.size
        guard let accessoryProvider = ChatInputAccessoryProvider(chatInteraction: chatInteraction), let sendProvider = ChatInputSendProvider(chatInteraction: chatInteraction) else { return nil }
        self.accessoryProvider = accessoryProvider
        self.accessoryPart = accessoryProvider
        attach.isHidden = chatInteraction.mode.customChatLink != nil
        self.sendProvider = sendProvider
        self.sendControl = sendProvider
        self.fieldHost = ChatInputDocumentFieldHost(frame: NSMakeRect(0, 0, 100, frameRect.height))
        self.textView = UITextView(frame: NSMakeRect(0, 0, 100, frameRect.height), interactions: textInteractions)
        self.textView.animatesTextPlacement = true
        self.rootGlass = ChatInputRootGlassLoomHost(context: chatInteraction.context, size: frameRect.size, chatTheme: theme)

        fieldHost.backgroundColor = .clear
        fieldHost.addSubview(textView)

        if let rootGlass {
            rootGlass.screen.role = "glass"
            sendControl.setMediaActionInnerGlassHidden(true)
            sendControl.setRootGlassPress { [weak self] transform, motion in
                self?.rootGlass?.press(.voice, transform: transform, motion: motion)
            }
            attach.setGlassPress { [weak self] transform, motion in
                self?.rootGlass?.press(.attach, transform: transform, motion: motion)
            }
        }
        attach.onMorphHoldChange = { [weak self] held in
            self?.rootGlass?.hold(.attach, held)
            self?.publish(transition: nil)
        }

        if let contents = chatInteraction.mode.customChatContents {
            chipsDisposable.set((contents.inputChips |> deliverOnMainQueue).start(next: { [weak self] chips in
                self?.setChips(chips)
            }))
            if contents.acceptsStagedFiles {
                stagedFilesDisposable.set((contents.stagedFiles |> deliverOnMainQueue).start(next: { [weak self] files in
                    self?.setStagedFiles(files)
                }))
            }
        }
    }

    deinit {
        chipsDisposable.dispose()
        stagedFilesDisposable.dispose()
    }

    func bind(document: ChatInputDocumentHost, root: NSView, mount: @escaping (NSView) -> Void) {
        self.document = document
        useGeometry(of: document.screen)
        document.onDocumentChange = { [weak self, weak document, weak root] in
            guard let self, let document else { return }
            useGeometry(of: document.screen)
            (root as? ChatInputView)?.onGeometryChange?()
        }
        self.root = root
        self.mount = mount
        rootGlass?.screen.attach(to: document, role: "glass")
        document.roleGlassPress = { [weak self] role, transform, motion in
            guard let rootGlass = self?.rootGlass else { return false }
            return rootGlass.press(role: role, transform: transform, motion: motion)
        }
        attach.attach(to: document)
        actions.attach(to: document)
        botMenu?.attach(to: document)
        sendAs?.attach(to: document)
        actions.onPlaceholderUpdate = { [weak root] in
            (root as? ChatInputView)?.updatePlaceholder()
        }
        accessoryProvider?.attach(to: document)
        sendProvider.screen.attach(to: document, role: "send")
        chipsProvider?.attach(to: document)
        stagedFilesProvider?.attach(to: document)
    }

    func setBotMenuVisible(_ visible: Bool, animated: Bool) -> Bool {
        guard (botMenu?.isVisible ?? false) != visible else { return false }
        if botMenu == nil, let model = ChatInputBotMenuModel(chatInteraction: chatInteraction) {
            if let botMenuTheme {
                model.updateLocalizationAndTheme(theme: botMenuTheme)
            }
            if rootGlass != nil {
                model.setGlassPress { [weak self] transform, motion in
                    self?.rootGlass?.press(.botMenu, transform: transform, motion: motion)
                }
            }
            if let document {
                model.attach(to: document)
            }
            botMenu = model
        }
        guard let botMenu else { return false }
        botMenu.setVisible(visible, animated: animated)
        return true
    }

    func prepareSendAs() -> ChatInputSendAsModel? {
        if sendAs == nil, let model = ChatInputSendAsModel(chatInteraction: chatInteraction) {
            if let document {
                model.attach(to: document)
            }
            sendAs = model
        }
        return sendAs
    }

    func mountContent(_ view: NSView) {
        mount?(view)
    }

    func setFrame(_ frame: NSRect, transition: ContainedViewLayoutTransition) {
        size = frame.size
    }

    func updateExpandImage(_ theme: TelegramPresentationTheme) {
        expand?.update(image: TelegramThemeHooks.shared.image(.iconExpandRichText).precomposed(theme.colors.text))
    }

    private func updateChipControlsVisibility(animated: Bool) {
        guard hasChips else { return }
        let hidden = chipControlsHidden
        actions.isHidden = hidden || richDraftPreview != nil
        if !hidden, animated {
            visibility.chipsFrom = 0
            visibility.chipsFade = ChatInputDocumentMotion(duration: 0.2, curve: "easeOut")
            appearToken += 1
            let token = appearToken
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self, self.appearToken == token else { return }
                self.visibility.chipsFrom = nil
                self.visibility.chipsFade = nil
                self.publish(transition: nil)
            }
        }
        publish(transition: nil)
    }

    private func setChips(_ chips: [ChatCustomInputChip]) {
        let hadChips = chipsProvider != nil
        if chips.isEmpty {
            chipsProvider?.detach(animated: false)
            chipsProvider = nil
        } else {
            let current: ChatInputChipsProvider?
            if let provider = chipsProvider {
                current = provider
            } else {
                current = ChatInputChipsProvider(context: chatInteraction.context)
                current?.setAttachMenu(attach.contextMenu, accessibilityLabel: L.voiceOver.attachMedia)
                chipsProvider = current
                if let document {
                    current?.attach(to: document)
                }
            }
            current?.update(chips)
        }
        attach.isHidden = chipsProvider != nil || chatInteraction.mode.customChatLink != nil
        if hadChips != (chipsProvider != nil) {
            richDraftHeightChanged?()
        }
    }

    private func setStagedFiles(_ files: [ChatCustomStagedFile]) {
        let hadFiles = stagedFilesProvider != nil
        if files.isEmpty {
            if let provider = stagedFilesProvider {
                provider.detach(animated: true)
                stagedFilesProvider = nil
            }
        } else {
            var isNew = false
            if stagedFilesProvider == nil, let provider = ChatInputStagedFilesProvider(context: chatInteraction.context) {
                provider.onRemove = { [weak self] id in
                    self?.chatInteraction.mode.customChatContents?.removeStagedFile(id)
                }
                provider.onEdit = { [weak self] id in
                    self?.chatInteraction.mode.customChatContents?.editStagedFile(id)
                }
                stagedFilesProvider = provider
                if let document {
                    provider.attach(to: document, animated: true)
                }
                isNew = true
            }
            stagedFilesProvider?.update(files, animated: !isNew)
        }
        if hadFiles != (stagedFilesProvider != nil) {
            richDraftHeightChanged?()
        }
        stagedFilesChanged?()
    }

    func updateLocalizationAndTheme(theme: TelegramPresentationTheme) {
        accessoryPart.updateLocalizationAndTheme(theme: theme)
        chipsProvider?.updateLocalizationAndTheme()
        actions.updateLocalizationAndTheme(theme: theme)
        attach.updateLocalizationAndTheme(theme: theme)
        botMenuTheme = theme
        botMenu?.updateLocalizationAndTheme(theme: theme)
        sendControl.updateLocalizationAndTheme(theme: theme)
    }

    private var richDraftSlotHeight: CGFloat {
        let minHeight = CGFloat(textView.min_height)
        let draftHeight = richDraftPreviewHeight - RichTextDraftPreviewView.vInset * 2
        return max(minHeight, min(richDraftPreviewHeight, draftHeight * 2 - minHeight))
    }

    func contentHeight(for width: CGFloat) -> CGFloat {
        contentHeight(for: width, measuredTextHeight: nil)
    }

    private func contentHeight(for width: CGFloat, measuredTextHeight: CGFloat?) -> CGFloat {
        if richDraftPreviewHeight > 0 {
            return richDraftSlotHeight + accessoryHeight + chipsHeight
        }
        if chatState == .selecting {
            return CGFloat(textView.min_height)
        }
        let base = (chatState == .normal || chatState == .editing || chatInteraction.voiceTranscription?.isActive == true) ? (measuredTextHeight ?? textViewSize(width).size.height) : CGFloat(textView.min_height)
        return base + accessoryHeight + chipsHeight
    }

    @discardableResult
    func setRichDraft(_ instantPage: InstantPage?, theme presentationTheme: TelegramPresentationTheme) -> Bool {
        let previousHeight = richDraftPreviewHeight
        if let instantPage = instantPage {
            let current: RichTextDraftPreviewView
            var isNew = false
            if let view = richDraftPreview {
                current = view
            } else {
                current = RichTextDraftPreviewView(frame: .zero)
                current.onSend = { [weak self] in
                    self?.sendRichDraft?()
                }
                current.onEditorContentChange = { [weak self] in
                    self?.richDraftContentChanged?()
                }
                current.onEditorHeightChange = { [weak self] in
                    guard let self = self, let preview = self.richDraftPreview else { return }
                    if let blocks = preview.currentOutgoing(), !richTextOutgoingHasContent(blocks) {
                        self.chatInteraction.setRichTextDraft(nil)
                        return
                    }
                    let width = max(40, self.textViewSize(self.size.width).size.width)
                    preview.maxContentHeight = max(CGFloat(self.textView.max_height), CGFloat(self.textView.min_height))
                    let h = preview.relayout(width: width)
                    if h != self.richDraftPreviewHeight {
                        self.richDraftPreviewHeight = h
                        self.richDraftHeightChanged?()
                    }
                    self.updateLayout(transition: .immediate)
                }
                richDraftPreview = current
                fieldHost.addSubview(current)
                isNew = true
            }
            let width = max(40, textViewSize(size.width).size.width)
            current.maxContentHeight = max(CGFloat(textView.max_height), CGFloat(textView.min_height))
            richDraftPreviewHeight = current.update(instantPage: instantPage, width: width, chatInteraction: chatInteraction, theme: presentationTheme)
            if isNew {
                let sendAsInset: CGFloat = sendAs?.isVisible == true ? 34 + 3 : 0
                let textLeftInset: CGFloat = 12 + sendAsInset
                let previewY = accessoryHeight + (richDraftSlotHeight - richDraftPreviewHeight) / 2
                current.frame = NSMakeRect(textLeftInset, previewY, width, richDraftPreviewHeight)
            }
        } else if let view = richDraftPreview {
            view.removeFromSuperview()
            richDraftPreview = nil
            richDraftPreviewHeight = 0
        }
        return previousHeight != richDraftPreviewHeight
    }

    private func textViewSize(_ width: CGFloat, countLines: Bool = false) -> (size: NSSize, height: CGFloat, lineCount: Int) {
        let root = rootFrames(width: width, contentHeight: textView.min_height, showAi: false)
        let textWidth = textWidth(in: root)
        let height: CGFloat
        let lineCount: Int
        if let input = textView.inputView as? InputView.InputTextView {
            (height, lineCount) = input.loomLayoutMeasurement(forWidth: textWidth, countLines: countLines)
        } else {
            height = textView.height(for: textWidth)
            lineCount = countLines ? textView.numberOfLines(for: textWidth) : 0
        }
        let fitted = dictationHeight.fit(min(max(height, textView.min_height), textView.max_height), transcribing: isTranscribing)
        return (NSMakeSize(textWidth, max(fitted, aiRewriteHeightFloor)), height, lineCount)
    }

    private func textWidth(in root: ChatInputRootLoomLayout.Frames) -> CGFloat {
        let leading: CGFloat = 10 + (sendAs?.isVisible == true ? 37 : 0)
        return max(0, root.field.width - leading - sendInset(in: root) - (hasChips ? 0 : actions.visibleWidth))
    }

    private func sendInset(in root: ChatInputRootLoomLayout.Frames) -> CGFloat {
        guard !hasChips, sendControl.isInField else { return 0 }
        return max(0, root.field.maxX - root.send.minX) + ChatInputSendModel.fieldTextGap
    }

    private func rootFrames(width: CGFloat, contentHeight: CGFloat, showAi: Bool) -> ChatInputRootLoomLayout.Frames {
        let button = ChatInputSendModel.buttonSize
        let desired = sendControl.desiredSize
        let attachHeight = metric("attachH", ChatInputAttachMenu.collapsedHeight)
        let sendWidth = metric("sendW", button.width)
        let fitsContent = sendProvider.active == .paid || sendProvider.active == .slow
        let input = ChatInputRootLoomLayout.Input(
            width: width,
            keyboardShown: chatInteraction.presentation.isKeyboardShown,
            bottomHeight: bottomHeight,
            contentHeight: contentHeight,
            edge: metric("edge", ChatInputView.inputSideInset),
            gap: metric("gap", 10),
            inputBottomInset: inputBottomInset,
            glassBottomMargin: metric("glassBottomMargin", ChatInputView.keyboardGlassBottomMargin),
            keyboardInset: metric("keyboardInset", 3),
            keyboardSide: metric("keyboardSide", 13),
            botMenu: botMenu.flatMap { $0.isVisible ? ($0.desiredSize, $0.glassFrame) : nil },
            attachSize: NSSize(width: metric("attachW", button.width) * attach.width / button.width,
                               height: attachHeight + (showAi ? ChatInputAttachMenu.expandedHeight - ChatInputAttachMenu.collapsedHeight : 0)),
            hasChips: hasChips,
            inField: sendControl.isInField,
            sendSize: NSSize(width: fitsContent ? max(sendWidth, desired.width) : sendWidth,
                             height: metric("sendH", desired.height)),
            fieldInset: metric("fieldInset", ChatInputSendModel.fieldInset),
            fieldHeight: metric("fieldH", ChatInputSendModel.fieldSize.height),
            chipsHeight: ChatInputChipsView.height
        )
        return rootLayout?.frames(input) ?? ChatInputDocumentLayout.root(input)
    }

    private func outer(_ rect: NSRect, in field: NSRect) -> NSRect {
        NSRect(x: field.minX + rect.minX, y: field.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    func updateLayout(transition: ContainedViewLayoutTransition) {
        let presentation = chatInteraction.presentation
        if let botMenu, botMenu.isVisible, let menu = presentation.botMenu {
            let compact = isTranscribing || !textView.string().isEmpty
            botMenu.update(menu, compact: compact, animated: transition.isAnimated)
            let desired = botMenu.desiredSize
            botMenu.updateLayout(size: desired, transition: transition)
        }

        let countLines = (presentation.state == .normal || presentation.state == .editing)
            && (presentation.interfaceState.editState?.loadingState ?? EditStateLoading.none) == EditStateLoading.none
        let (textSize, textHeight, lineCount) = textViewSize(size.width, countLines: countLines)
        let contentHeight = self.contentHeight(for: size.width, measuredTextHeight: textSize.height)
        let hasExpandedText = countLines && lineCount >= 4
        let showAi = hasExpandedText && chatInteraction.peerId.namespace != Namespaces.Peer.SecretChat

        let root = rootFrames(width: size.width, contentHeight: contentHeight, showAi: showAi)
        let containerWidth = root.field.width
        let fieldContentWidth = containerWidth - sendInset(in: root)
        let sendSize = root.send.size
        let nativeTextSize = NSSize(width: textWidth(in: root),
                                    height: max(0, textSize.height + root.field.height - contentHeight))

        accessoryPart.measureSize(containerWidth - 20)

        var previewHeight: CGFloat?
        if let preview = richDraftPreview {
            let measured = preview.relayout(width: textSize.width)
            if measured != richDraftPreviewHeight {
                richDraftPreviewHeight = measured
                DispatchQueue.main.async { [weak self] in
                    self?.richDraftHeightChanged?()
                }
            }
            previewHeight = richDraftPreviewHeight
        }

        let showExpand = ((showAi && presentation.state == .normal) || richDraftPreview != nil) && chatInteraction.interactionContext.appConfiguration.isRichTextEditorEnabled && !chatInteraction.assistantLayout

        let field = ChatInputDocumentLayout.field(ChatInputDocumentLayout.Field(
            width: containerWidth,
            contentWidth: fieldContentWidth,
            contentHeight: root.field.height,
            textSize: nativeTextSize,
            accessorySize: accessoryPart.size,
            accessoryShown: accessoryPart.isVisibility(),
            replyAccessoryHeight: replyAccessoryHeight,
            accessoryHeight: accessoryHeight,
            staged: stagedFilesProvider != nil,
            sendAs: sendAs?.isVisible == true,
            richDraftHeight: previewHeight,
            richDraftSlot: richDraftSlotHeight,
            expand: showExpand ? ChatInputDocumentExpandButton.size : nil,
            entertainment: ChatInputActionsShared.entertainmentSize,
            hasChips: hasChips,
            inField: sendControl.isInField,
            sendSize: sendSize
        ))

        let content = root.content
        let attachFrame = root.attach.offsetBy(dx: content.minX, dy: content.minY)
        attach.setAI(visible: showAi, transition: transition)

        rootGlass?.layout(size: size)

        var accessoryStart: NSRect?
        if accessoryPart.isVisibility(), transition.isAnimated, let previous = last?.field.accessory, previous.minY < field.accessory.minY {
            accessoryStart = field.accessory
        }
        if let view = accessoryPart as? NSView {
            view.frame = outer(field.accessory, in: root.field)
        }
        accessoryPart.updateLayout(field.accessory.size, transition: transition)
        if let pluginAccessoryView {
            transition.updateFrame(view: pluginAccessoryView, frame: NSMakeRect(2, replyAccessoryHeight + stagedFilesHeight, max(0, containerWidth - 4), pluginAccessoryHeight))
        }

        if let preview = richDraftPreview, let frame = field.preview {
            textView.isHidden = true
            transition.updateFrame(view: preview, frame: frame)
        } else {
            textView.isHidden = false
            let natural = min(max(textHeight, CGFloat(textView.min_height)), CGFloat(textView.max_height))
            textView.textAnchorHeight = natural < field.text.height ? natural : nil
            transition.updateFrame(view: textView, frame: field.text)
            textView.updateLayout(size: field.text.size, textHeight: textHeight, transition: transition)
        }

        updateExpand(shown: field.expand != nil)

        actions.updateLayout(size: field.actions.size, transition: transition)
        actions.isHidden = richDraftPreview != nil || chipControlsHidden

        if let view = sendControl as? NSView {
            view.frame = root.send
        }
        let defaultField = ChatInputSendModel.fieldSize
        let fieldWidth = sendControl.desiredSize.width == defaultField.width ? sendSize.width : metric("sendW", defaultField.width)
        let fieldHeight = (sendControl.isInField ? root.voiceGlass?.height : nil) ?? metric("fieldH", defaultField.height)
        sendControl.updateLayout(size: sendSize, field: NSSize(width: fieldWidth, height: fieldHeight))

        updateGlass(root: root, attachFrame: attachFrame, keyboardGlassHeight: root.keyboardGlass.height, transition: transition)

        let keyboardStart = ChatInputDocumentLayout.keyboardStart(previous: last?.root.bottom, next: root.bottom, animated: transition.isAnimated, grown: lastLayoutHeight.map { size.height - $0 } ?? 0)
        lastLayoutHeight = size.height
        last = (root, field, showAi)
        updateRecordingLayout?(root.content, transition)
        let sendSpring = springsFieldMerge && transition.isAnimated
        publish(transition: transition, accessoryStart: accessoryStart, keyboardStart: keyboardStart, sendStart: sendSpring ? root.send.offsetBy(dx: -ChatInputDocumentComposer.sendAppearOffset, dy: 0) : nil, sendMotion: sendSpring ? ChatInputDocumentMotion(duration: ChatInputRootGlassLoomHost.Motion.fieldSpring.duration, curve: ChatInputRootGlassLoomHost.Motion.fieldSpring.curve) : nil)
    }

    private func updateExpand(shown: Bool) {
        if shown {
            if expand == nil, let document {
                let image = TelegramThemeHooks.shared.image(.iconExpandRichText).precomposed(theme.colors.text)
                if let button = ChatInputDocumentExpandButton(context: chatInteraction.context, image: image) {
                    button.onTap = { [weak self] in
                        self?.openRichEditor?()
                    }
                    button.screen.attach(to: document, role: "expand")
                    expand = button
                }
            }
        } else if let button = expand {
            button.screen.detach()
            expand = nil
        }
    }

    private func updateGlass(root: ChatInputRootLoomLayout.Frames, attachFrame: NSRect, keyboardGlassHeight: CGFloat, transition: ContainedViewLayoutTransition) {
        guard let rootGlass else { return }
        let inputBarBottom = root.content.minY
        let attachGhostFrame = root.attachGlass ?? NSRect(x: attachFrame.minX, y: inputBarBottom, width: attachFrame.width, height: attachFrame.height)
        let textGhostFrame = root.textGlass
        let botGhostFrame: NSRect? = root.botMenuGlass
        let keyboardGhostFrame = root.keyboardGhost
        let morphSlots = glassSlotsOverride?()
        var attachTarget: NSRect? = hasChips ? nil : attachGhostFrame
        var textTarget = textGhostFrame
        var voiceTarget: NSRect? = hasChips && !sendControl.isInField ? nil : (root.voiceGlass ?? root.send)
        var botTarget = botGhostFrame
        if let morphSlots {
            attachTarget = morphSlots.attach
            textTarget = morphSlots.text
            voiceTarget = morphSlots.voice
            if botTarget != nil {
                botTarget = morphSlots.attach ?? morphSlots.text
            }
        }
        let motion = ChatInputRootGlassLoomHost.Motion(transition)
        let fieldMotion = springsFieldMerge && transition.isAnimated && rootGlass.mergesGlass ? ChatInputRootGlassLoomHost.Motion.fieldSpring : motion
        let botMenuAppearing = transition.isAnimated && morphSlots == nil && (rootGlass.frame(.botMenu) == nil || !rootGlass.isVisible(.botMenu))
        let botSeed = botMenuAppearing ? botTarget.map { NSMakeRect($0.minX, $0.minY, $0.height, $0.height) } : nil
        rootGlass.set(.attach, frame: attachTarget, hidden: attachTarget == nil || attach.isMorphHeld, motion: motion)
        let textResizes = rootGlass.frame(.text).map { $0.height != textTarget.height } ?? false
        rootGlass.set(.text, frame: textTarget, hidden: false, motion: textResizes ? motion : fieldMotion)
        rootGlass.set(.voice, frame: voiceTarget, hidden: voiceTarget == nil, motion: fieldMotion)
        rootGlass.set(.botMenu, frame: botTarget, hidden: botTarget == nil, motion: motion, from: botSeed)
        rootGlass.set(.keyboard, frame: morphSlots == nil ? keyboardGhostFrame : nil, hidden: keyboardGlassHeight <= 0 || morphSlots != nil, motion: motion)
        rootGlass.commit()
    }

    private func currentVisibility() -> ChatInputDocumentLayout.Visibility {
        var result = visibility
        result.hidden = isHidden
        result.attachHidden = attach.isHidden
        result.sendHidden = sendControl.isHidden
        result.actionsHidden = richDraftPreview != nil || chipControlsHidden
        result.chipsHidden = chipControlsHidden
        return result
    }

    func publish(transition: ContainedViewLayoutTransition?, accessoryStart: NSRect? = nil, keyboardStart: NSRect? = nil, sendStart: NSRect? = nil, sendMotion: ChatInputDocumentMotion? = nil) {
        guard let document, let last else { return }
        let extras = ChatInputDocumentLayout.Extras(
            showAi: last.showAi,
            accessoryShown: accessoryPart.isVisibility(),
            glassCanvas: rootGlass?.view.frame,
            keyboardHeight: keyboardHeight,
            accessoryStart: accessoryStart,
            keyboardStart: keyboardStart,
            botMenu: botMenu?.documentFrame(edge: ChatInputView.inputSideInset, contentY: last.root.content.minY, height: size.height),
            sendStart: sendStart,
            sendMotion: sendMotion
        )
        let overlays = overlay?()
        let inputs = PlacementInputs(size: size, root: last.root, field: last.field, visibility: currentVisibility(), extras: extras,
                                     overlays: overlays?.placements ?? [:], overlayOrder: overlays?.order ?? [])
        guard inputs != lastPlacementInputs else {
            if let transition {
                document.sync(transition: transition)
            }
            return
        }
        lastPlacementInputs = inputs
        var placements = ChatInputDocumentLayout.placements(size: size, root: last.root, field: last.field, visibility: inputs.visibility, extras: extras)
        for (role, placement) in inputs.overlays {
            placements[role] = placement
        }
        let order = ChatInputDocumentLayout.order + inputs.overlayOrder
        if let transition {
            document.place(placements, order: order, transition: transition)
        } else {
            document.setPlacements(placements, order: order)
        }
    }

    func setContentOpacity(_ value: CGFloat, animated: Bool) {
        visibility.contentOpacity = Double(value)
        visibility.contentFade = animated ? ChatInputDocumentMotion(duration: 0.2, curve: "easeOut") : nil
        publish(transition: nil)
    }

    func resetContentOpacity() {
        visibility.contentOpacity = 1
        visibility.contentFade = nil
        publish(transition: nil)
    }

    func animateAppear(from: CGFloat, duration: Double, timingFunction: CAMediaTimingFunctionName) {
        let curve: String
        switch timingFunction {
        case .linear:
            curve = "linear"
        case .easeIn:
            curve = "easeIn"
        case .easeInEaseOut:
            curve = "easeInOut"
        case .easeOut, .default:
            curve = "easeOut"
        default:
            curve = ChatInputRootGlassLoomHost.Motion(.animated(duration: duration, curve: .spring)).curve
        }
        morphToken += 1
        let token = morphToken
        visibility.opacity = 1
        visibility.from = Double(from)
        visibility.fade = ChatInputDocumentMotion(duration: duration, curve: curve)
        publish(transition: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, self.morphToken == token else { return }
            self.visibility.from = nil
            self.visibility.fade = nil
            self.publish(transition: nil)
        }
    }

    func morphFadeIn(duration: Double) {
        morphToken += 1
        let token = morphToken
        visibility.opacity = 1
        visibility.from = 0
        visibility.fade = ChatInputDocumentMotion(duration: duration, curve: "easeOut")
        publish(transition: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, self.morphToken == token else { return }
            self.visibility.from = nil
            self.visibility.fade = nil
            self.publish(transition: nil)
        }
    }

    func morphFadeOut(duration: Double, fadeOut: Double, completion: @escaping () -> Void) {
        morphToken += 1
        let token = morphToken
        visibility.opacity = 0
        visibility.from = nil
        visibility.fade = ChatInputDocumentMotion(duration: fadeOut, curve: "linear")
        publish(transition: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, self.morphToken == token else { return }
            completion()
        }
    }

    func clearMorphFade() {
        morphToken += 1
        visibility.opacity = 1
        visibility.from = nil
        visibility.fade = nil
        publish(transition: nil)
    }

    func glassSlots(of panel: ChatInputGlassMorphing, visible: Bool) -> ChatInputGlassSlots? {
        guard let slots = panel.glassMorphSlots(visible: visible), let root else {
            return nil
        }
        return ChatInputGlassSlots(
            attach: slots.attach.map { root.convert($0, from: panel) },
            text: root.convert(slots.text, from: panel),
            voice: slots.voice.map { root.convert($0, from: panel) }
        )
    }

    func visibleGlassSlots() -> ChatInputGlassSlots? {
        guard let rootGlass, let root, let text = rootGlass.visibleFrame(.text, in: root) else {
            return nil
        }
        return ChatInputGlassSlots(attach: rootGlass.visibleFrame(.attach, in: root), text: text, voice: rootGlass.visibleFrame(.voice, in: root))
    }

    func startGlass(at slots: ChatInputGlassSlots) {
        guard let rootGlass else { return }
        var frames: [ChatInputRootGlassLoomHost.Slot: NSRect] = [:]
        frames[.attach] = slots.attach
        frames[.text] = slots.text
        frames[.voice] = slots.voice
        if botMenu?.isVisible == true {
            frames[.botMenu] = slots.attach ?? slots.text
        }
        rootGlass.start(frames)
    }
}
