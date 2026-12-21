import Cocoa
import ChatHistoryModel
import InputTextView
import InputView
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme

final class PeerInfoNoteSuggestions {
    struct Context {
        let account: any AccountContextProtocol
        let viewport: PeerInfoLoomPage
        let content: NSView
    }

    private struct Query: Equatable {
        let range: NSRange
        let emoji: String

        init(range: NSRange, emoji: String) {
            self.range = range
            self.emoji = emoji
        }

        static func from(_ state: Updated_ChatTextInputState) -> Self? {
            let input = state.textInputState()
            guard let (query, kind, _) = ChatHistoryModelHooks.shared.textInputStateContextQueryRange(input, false),
                  kind.contains(.swapEmoji) else { return nil }
            let range = NSRange(query, in: input.inputText)
            guard range.length > 0, !input.isAnimatedEmoji(at: range) else { return nil }
            return Self(range: range, emoji: String(input.inputText[query]))
        }
    }

    private let request = MetaDisposable()
    private weak var editor: InputEditingSession?
    private var context: (() -> Context?)?
    private var query: Query?
    private var generation = 0
    private var panel: InputSwapSuggestionsPanel?
    private var observers: [NSObjectProtocol] = []
    private var viewportObserver: (() -> Void)?

    deinit {
        request.dispose()
        removeObservers()
        panel?.removeFromSuperview()
    }

    func update(editor: InputEditingSession, state: Updated_ChatTextInputState, context: @escaping () -> Context?) {
        guard let contextNow = context(), let query = Query.from(state),
              Self.isVisible(editor, query: query, viewport: contextNow.viewport) else {
            reset()
            return
        }
        if self.editor === editor, self.query == query {
            updateLayout()
            return
        }
        begin(editor: editor, query: query, context: context, viewport: contextNow.viewport)
        let generation = self.generation
        let account = contextNow.account
        let signal = InputSwapSuggestionsPanelItems(query.emoji, peerId: account.peerId, context: account, ignorePremium: true)
            |> deliverOnMainQueue
        request.set(signal.start(next: { [weak self, weak editor] files in
            guard let self, let editor, self.generation == generation else { return }
            guard Query.from(editor.interactions.presentation) == query else {
                self.reset()
                return
            }
            self.present(files, animated: true)
        }))
    }

    func updateLayout() {
        guard let editor, let query else { return }
        guard let context = context?(), Self.isVisible(editor, query: query, viewport: context.viewport) else {
            reset()
            return
        }
        panel?.updateRect(transition: .immediate)
    }

    func responderDidChange(_ editor: InputEditingSession) {
        guard self.editor === editor else { return }
        updateLayout()
    }

    func reset() {
        generation &+= 1
        query = nil
        context = nil
        editor = nil
        request.set(nil)
        removeObservers()
        panel?.removeFromSuperview()
        panel = nil
    }

    private func begin(editor: InputEditingSession, query: Query, context: @escaping () -> Context?, viewport: PeerInfoLoomPage) {
        reset()
        self.editor = editor
        self.query = query
        self.context = context
        let center = NotificationCenter.default
        viewportObserver = viewport.peerInfoObserveViewport { [weak self] in
            self?.updateLayout()
        }
        observers = [
            center.addObserver(forName: NSWindow.didResignKeyNotification, object: editor.editorWindow, queue: nil) { [weak self] _ in
                self?.reset()
            },
        ]
    }

    private func removeObservers() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        viewportObserver?()
        viewportObserver = nil
    }

    private static func isVisible(_ editor: InputEditingSession, query: Query, viewport: PeerInfoLoomPage) -> Bool {
        guard let window = editor.editorWindow, window.isKeyWindow,
              window.firstResponder === editor.responder, editor.interactions.canMutateContent else { return false }
        let anchor = editor.highlight(for: query.range, whole: false)
        let point = NSPoint(x: anchor.midX, y: anchor.midY)
        return !anchor.isEmpty && editor.visibleEditorRect.contains(point)
            && viewport.visibleRect.contains(viewport.convert(editor.windowPoint(fromEditor: point), from: nil))
    }

    private func present(_ files: [TelegramMediaFile], animated: Bool) {
        guard !files.isEmpty, let editor, let query, let context = context?(),
              Self.isVisible(editor, query: query, viewport: context.viewport) else {
            reset()
            return
        }
        let panel = self.panel ?? InputSwapSuggestionsPanel(
            inputView: editor, anchorView: editor.scrollView, textContent: editor.scrollView.contentView, relativeView: context.content,
            window: context.account.window, context: context.account, presentation: theme,
            highlightRect: { [weak editor] range, whole in
                guard let editor else { return .zero }
                return editor.scrollView.convert(editor.windowRect(fromEditor: editor.highlight(for: range, whole: whole)), from: nil)
            }
        )
        let isNew = self.panel == nil
        self.panel = panel
        panel.allowsSelection = { [weak self, weak editor, weak panel] range, emoji in
            guard let self, let editor, let panel, self.panel === panel,
                  self.query == Query(range: range, emoji: emoji), let context = self.context?() else { return false }
            return Self.isVisible(editor, query: query, viewport: context.viewport)
        }
        panel.apply(files, range: query.range, animated: animated, isNew: isNew)
    }
}
