import ChatCore
import Cocoa
import LoomAppKit; import FoundationUtils
import SwiftSignalKit
import TelegramCore
import InputView
import InputTextView
import FeatureNavigation
import InputDataUI
import AppAnalytics
import TelegramContext
import LoomCore
import LoomUI

struct ChatDictationEnhanceStyle {
    static let fixId = "fix"
    private static let selectedKey = "kChatDictationEnhanceStyle"

    let id, title: String
    let fileId: Int64?
    let reference: TelegramComposeAIMessageMode.CloudStyle.Reference?

    static var selectedId: String {
        get { UserDefaults.standard.string(forKey: selectedKey) ?? fixId }
        set { UserDefaults.standard.set(newValue, forKey: selectedKey) }
    }

    init(id: String, title: String, fileId: Int64?, reference: TelegramComposeAIMessageMode.CloudStyle.Reference?) {
        self.id = id
        self.title = title
        self.fileId = fileId
        self.reference = reference
    }

    init(cloud: TelegramComposeAIMessageMode.CloudStyle) {
        switch cloud.content {
        case let .standard(standard):
            self.init(id: standard.type, title: standard.title, fileId: standard.emojiFileId, reference: cloud.reference)
        case let .custom(custom):
            self.init(id: "custom_\(custom.id)", title: custom.title, fileId: custom.emojiFileId, reference: cloud.reference)
        }
    }

    static func configured(_ context: any AccountContextProtocol) -> [ChatDictationEnhanceStyle] {
        if let data = context.appConfiguration.data, let styles = data["ai_compose_styles"] as? [[Any]] {
            return styles.compactMap { entry in
                guard entry.count >= 3, let id = entry[0] as? String, let title = entry[2] as? String else { return nil }
                return ChatDictationEnhanceStyle(id: id, title: title, fileId: (entry[1] as? String).flatMap { Int64($0) }, reference: .standard(id))
            }
        }
        return []
    }
}

final class ChatDictationEnhancer {
    private static let visibleDuration: Double = 8

    private weak var chatInteraction: ChatInteraction?
    private weak var host: (any ChatVoiceTranscriptionPanelHost)?
    private weak var editor: InputEditingSession?
    private let effect: ChatDictationTextEffect?
    private let view: ChatDictationEnhanceLoom
    private let disposable = MetaDisposable(), stylesDisposable = MetaDisposable()
    private var styles: [ChatDictationEnhanceStyle]
    private var isMenuOpen = false
    private let range: NSRange
    private let snapshot: String
    private var expected: String?
    private var readyAt: CFTimeInterval = 0
    private var isEnded = false
    private var hideToken = 0
    var onEnd: (() -> Void)?

    static func canOffer(chatInteraction: ChatInteraction, range: NSRange) -> Bool {
        guard chatInteraction.presentation.state == .normal, chatInteraction.presentation.peer?.isSecretChat != true else { return false }
        let text = chatInteraction.presentation.effectiveInput.inputText as NSString
        guard range.length > 0, NSMaxRange(range) <= text.length else { return false }
        return ChatInputDictationText.enhanceableText(text.substring(with: range)) != nil
    }

    init?(chatInteraction: ChatInteraction, host: any ChatVoiceTranscriptionPanelHost, effect: ChatDictationTextEffect?, range: NSRange) {
        guard let view = ChatDictationEnhanceLoom(context: chatInteraction.context) else { return nil }
        self.view = view
        self.chatInteraction = chatInteraction
        self.host = host
        self.editor = host.transcriptionEditor
        self.effect = effect
        self.range = range
        self.snapshot = chatInteraction.presentation.effectiveInput.inputText
        self.styles = ChatDictationEnhanceStyle.configured(chatInteraction.context)
        view.onEnhance = { [weak self] in self?.enhance() }
        view.onStyles = { [weak self] event in self?.showStyles(event) }
        stylesDisposable.set((chatInteraction.context.engine.messages.composeAIMessageStyles() |> deliverOnMainQueue).start(next: { [weak self] cloud in
            let items = cloud.map { ChatDictationEnhanceStyle(cloud: $0) }
            if !items.isEmpty { self?.styles = items }
        }))
        view.anchor = { [weak self] container in self?.anchorX(in: container) }
    }

    deinit {
        disposable.dispose()
        stylesDisposable.dispose()
        (view.surfaceWindow as? Window)?.removeAllHandlers(for: view.handlerKey)
    }

    private func showStyles(_ event: NSEvent) {
        guard !isEnded, !view.isWorking else { return }
        let context = chatInteraction?.context
        let styles: [Value] = context == nil ? [] : self.styles.map { style in
            .record([
                "id": .string(style.id),
                "title": .string(style.title),
                "fileId": style.fileId.map { .int(Int($0)) } ?? .null,
            ])
        }
        let data: [String: Value] = [
            "fixId": .string(ChatDictationEnhanceStyle.fixId),
            "selected": .string(ChatDictationEnhanceStyle.selectedId),
            "styles": .list(styles),
        ]
        guard let anchor = view.screen.menuView else { return }
        var options = LoomMenuHost.Options()
        isMenuOpen = true
        hideToken += 1
        options.onClose = { [weak self] in
            guard let self, self.isMenuOpen else { return }
            self.isMenuOpen = false
            if !self.isEnded, !self.view.isWorking { self.scheduleHide(after: 4) }
        }
        let shown = LoomMenuHost.show("chat.input.enhance.menu", bundle: ChatInputPanelBundle.bundle, data: data, event: event, for: anchor, account: context, options: options) { [weak self] id in
            if id == "editor" {
                self?.openEditor()
            } else if id.hasPrefix("style:") {
                self?.choose(String(id.dropFirst(6)))
            }
        }
        if !shown { options.onClose?() }
    }

    private func choose(_ id: String) {
        isMenuOpen = false
        ChatDictationEnhanceStyle.selectedId = id
        enhance()
    }

    private func openEditor() {
        isMenuOpen = false
        let chatInteraction = self.chatInteraction
        end(animated: true)
        chatInteraction?.openAIEditor(morphRegion: nil)
    }

    private func selectedStyle() -> TelegramComposeAIMessageMode.CloudStyle.Reference? {
        let id = ChatDictationEnhanceStyle.selectedId
        guard id != ChatDictationEnhanceStyle.fixId else { return nil }
        if let style = styles.first(where: { $0.id == id }) { return style.reference }
        return id.hasPrefix("custom_") ? nil : .standard(id)
    }

    func show(after delay: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, !self.isEnded else { return }
            guard let host = self.host, self.chatInteraction?.presentation.effectiveInput.inputText == self.snapshot else {
                self.end(animated: false)
                return
            }
            guard host.showDictationEnhanceLoom(self.view) else { return self.end(animated: false) }
            self.installOutsideClick()
            self.scheduleHide(after: Self.visibleDuration)
        }
    }

    func inputDidChange(_ input: ChatTextInputState) {
        guard !isEnded, input.inputText != (expected ?? snapshot) else { return }
        cancel()
    }

    func cancel() {
        guard !isEnded else { return }
        disposable.set(nil)
        if view.isWorking { effect?.cancelReveal() }
        end(animated: true)
    }

    private func scheduleHide(after delay: Double) {
        hideToken += 1
        let token = hideToken
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, token == self.hideToken, !self.isEnded, !self.view.isWorking else { return }
            if self.view.isMouseInside || self.isMenuOpen {
                self.scheduleHide(after: 1.5)
            } else {
                self.end(animated: true)
            }
        }
    }

    private func installOutsideClick() {
        guard let window = view.surfaceWindow as? Window else { return }
        let handler: (NSEvent) -> KeyHandlerResult = { [weak self] event in
            guard let self, !self.view.isWorking else { return .rejected }
            if !self.view.containsWindowPoint(event.locationInWindow) { self.end(animated: true) }
            return .rejected
        }
        window.set(mouseHandler: handler, with: view.handlerKey, for: .leftMouseDown, priority: .supreme)
        window.set(mouseHandler: handler, with: view.handlerKey, for: .rightMouseDown, priority: .supreme)
    }

    private func anchorX(in container: NSView) -> CGFloat? {
        guard let editor else { return nil }
        let text = editor.editorString as NSString
        let range = NSIntersectionRange(self.range, NSMakeRange(0, text.length))
        guard range.length > 0 else { return nil }
        let trimmed = text.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let end = text.range(of: trimmed, options: .backwards, range: range)
        guard end.location != NSNotFound else { return nil }
        let last = text.rangeOfComposedCharacterSequence(at: NSMaxRange(end) - 1)
        guard let rect = editor.textRect(forCharacterRange: last) else { return nil }
        return container.convert(editor.windowRect(fromEditor: rect), from: nil).maxX
    }

    private func enhance() {
        guard !isEnded, !view.isWorking, let chatInteraction else { return }
        let input = chatInteraction.presentation.effectiveInput
        let text = input.inputText as NSString
        guard input.inputText == snapshot, NSMaxRange(range) <= text.length, let segment = ChatInputDictationText.enhanceableText(text.substring(with: range)) else {
            end(animated: true)
            return
        }
        hideToken += 1
        view.startWorking()
        let impact = view.flowContainer.flatMap { landingSpot(in: $0) }
        let animated = effect?.canAnimate == true
        let landing = view.flow(into: animated ? impact?.rect : nil)
        if let impact, landing > 0 {
            effect?.ripple(range: range, from: impact.index, after: landing - 0.06, tint: view.accentColor)
        }
        effect?.loopShimmer(range: range, after: landing > 0 ? landing + 0.6 : 0)
        readyAt = CACurrentMediaTime() + (landing > 0 ? landing + 1.0 : 0)
        let context = chatInteraction.context
        let analyticsContext = chatInteraction.captureAnalyticsContext()
        let style = selectedStyle()
        let signal = context.engine.messages.composeMessageWithAI(text: segment, entities: [], proofread: style == nil, changeStyle: style)
        |> deliverOnMainQueue
        disposable.set(analyticsContext.preservingPresentation(signal).start(next: { [weak self] result in
            self?.whenReady { self?.apply(result.0) }
        }, error: { [weak self] error in
            self?.whenReady { self?.fail(error, analyticsContext: analyticsContext) }
        }))
    }

    private func whenReady(_ action: @escaping () -> Void) {
        let wait = readyAt - CACurrentMediaTime()
        if wait > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: action) } else { action() }
    }

    private func landingSpot(in container: NSView) -> (rect: NSRect, index: Int)? {
        guard let editor else { return nil }
        let length = editor.editorString.utf16.count
        let range = NSIntersectionRange(self.range, NSMakeRange(0, length))
        guard range.length > 0 else { return nil }
        let visible = editor.visibleEditorRect
        var first, union: NSRect?
        for line in editor.lineTextRects(forCharacterRange: range) {
            let rect = line.rect.intersection(visible)
            guard !rect.isEmpty else { continue }
            first = first ?? rect
            union = union.map { $0.union(rect) } ?? rect
        }
        guard let first, let union else { return nil }
        let line = container.convert(editor.windowRect(fromEditor: first), from: nil)
        let x = min(max(view.frameInContainer.midX, line.minX + 6), line.maxX - 6)
        let point = editor.editorPoint(fromWindow: container.convert(NSMakePoint(x, line.midY), to: nil))
        guard let index = editor.characterIndex(at: point) else { return nil }
        return (container.convert(editor.windowRect(fromEditor: union), from: nil), min(max(index, range.location), NSMaxRange(range) - 1))
    }

    private func apply(_ improved: String) {
        guard !isEnded, let chatInteraction else { return }
        let input = chatInteraction.presentation.effectiveInput
        guard input.inputText == snapshot, let replaced = ChatInputDictationText.replacingSegment(input.textInputState(), range: range, with: improved) else {
            effect?.settleShimmer(range: range, text: nil)
            end(animated: true)
            return
        }
        let selection = ChatInputDictationText.selection(input.selectionRange, afterReplacing: range, length: replaced.range.length)
        let before = (input.inputText as NSString).substring(with: range)
        let after = (replaced.text.string as NSString).substring(with: replaced.range)
        let changes = ChatInputDictationText.changedCharacters(from: before, to: after).map { NSRange(location: $0.location + replaced.range.location, length: $0.length) }
        expected = replaced.text.string
        effect?.settleShimmer(range: replaced.range, text: replaced.text.string)
        var updated = replaced.text
        updated.selectionRange = selection
        chatInteraction.updateEffectiveInputState(updated.textInputState())
        effect?.arrive(ranges: changes, within: replaced.range, text: replaced.text.string, tint: view.accentColor)
        effect?.redraw()
        end(animated: true)
    }

    private func fail(_ error: TranslationError, analyticsContext: AnalyticsContext) {
        guard !isEnded, let chatInteraction else { return }
        effect?.settleShimmer(range: range, text: nil)
        end(animated: true)
        let context = chatInteraction.context
        if case .limitExceeded = error {
            FeatureNavigationAppActions.showPremiumBoardingObserved(context, context.window, .aiCompose, false, nil, analyticsContext: analyticsContext)
        } else {
            LoomAppUI.toast(L.unscoped.unknownError, for: context.window)
        }
    }

    private func end(animated: Bool) {
        guard !isEnded else { return }
        isEnded = true
        hideToken += 1
        (view.surfaceWindow as? Window)?.removeAllHandlers(for: view.handlerKey)
        host?.hideDictationEnhanceLoom(view, animated: animated)
        let onEnd = self.onEnd
        self.onEnd = nil
        onEnd?()
    }
}
