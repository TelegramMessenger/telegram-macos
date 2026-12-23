import Foundation
import LoomCore
import LoomUI
import InputDataUI
import PlatformServices; import FoundationUtils; import Colors
import ChatInputPanel
import InputTextView

final class ChatAIRewriteAnimation {
    private struct Word {
        let range: NSRange
        let ghost: LoomTextGhost
    }

    private weak var field: LoomView?
    private let sendRect: () -> NSRect?
    private let setIconHidden: (Bool) -> Void
    private weak var editor: InputEditingSession?
    private let light: LoomEmbeddedScreen
    private let plane: LoomEmbeddedScreen
    private var ticker: LoomFrameLink?
    private let start = PlatformClock.now
    private var revealStart: TimeInterval?
    private var words: [Word] = []
    private var originalCaretColor: PlatformColor?
    private let hiddenCaretIndicators = EditorHiddenCaretIndicators()
    private let wordTint: PlatformColor
    private var dissolvedText: LoomTextGhost?

    init?(field: LoomView, send anchor: ChatInputSendAnchor, editor: InputEditingSession, environment: LoomUIEnvironment) {
        let dark = editor.isEditorDark
        let images = LoomSnapshotImages()
        images.set(anchor.icon, for: "send-icon")
        guard let fieldParent = field.superview, let buttons = anchor.screen.presenter?.view, editor.editorWindow != nil,
              let light = LoomEmbeddedScreen(.bundled(id: "chat.ai-rewrite-light", bundle: .module), environment: environment, account: nil, frame: .zero,
                                             state: ["dark": .bool(dark), "start": .double(start)]),
              let plane = LoomEmbeddedScreen(.bundled(id: "chat.ai-rewrite-plane", bundle: .module), environment: environment, account: nil, frame: .zero,
                                             state: ["start": .double(start)], images: images) else { return nil }
        (self.light, self.plane) = (light, plane)
        self.field = field
        self.sendRect = anchor.rect
        self.setIconHidden = anchor.setIconHidden
        self.editor = editor
        wordTint = dark ? PlatformColor(red: 0.18, green: 0.63, blue: 1, alpha: 1)
                        : PlatformColor(red: 0.05, green: 0.39, blue: 0.87, alpha: 1)
        [light, plane].forEach { $0.view.passesThroughNonInteractive = true }
        fieldParent.addSubview(light.view, positioned: .below, relativeTo: field)
        buttons.addSubview(plane.view)
        anchor.setIconHidden(true)
        originalCaretColor = editor.caretColor
        editor.caretColor = .clear
        step()
        ticker = LoomScreenFrames.shared.link(maxFps: 120, { [weak self] _ in
            self?.step()
        })
    }

    deinit {
        stop()
    }

    var remainingProcessingTime: Double {
        max(0, ChatAIRewriteMotion.minimumProcessing - (PlatformClock.now - start))
    }

    func dissolveDraft() {
        guard let editor, let ghost = editor.ghost(in: editor.visibleEditorRect) else { return }
        editor.attach(ghost)
        dissolvedText = ghost
        LoomHostMotion.host.play("dissolve", [], [editor.motion("dissolve", of: ghost)])
        ghost.opacity = 0
    }

    func revealWords() {
        defer {
            let now = PlatformClock.now
            revealStart = now
            [light, plane].forEach { _ = $0.handle("reveal", [.double(now)]) }
            step()
        }
        guard let editor else { return }
        editor.ensureTextLayout()
        let visible = editor.visibleEditorRect
        guard let visibleText = editor.characterRange(intersecting: visible) else { return }
        for wordRange in ChatAIRewriteMotion.wordRanges(in: editor.editorString, within: visibleText, limit: 160) {
            for line in editor.lineTextRects(forCharacterRange: wordRange) {
                let rect = line.rect.insetBy(dx: -4, dy: -3).integral
                guard rect.intersects(visible), let ghost = editor.ghost(of: line.characterRange, in: rect, tint: wordTint, blurs: true) else { continue }
                ghost.opacity = 0
                ghost.blurRadius = 5
                editor.attach(ghost, below: dissolvedText)
                words.append(Word(range: line.characterRange, ghost: ghost))
            }
        }
        for word in words {
            editor.setEffectColor(PlatformColor.clear, forCharacterRange: word.range)
        }
    }

    func stop() {
        guard let originalCaretColor else { return }
        self.originalCaretColor = nil
        ticker?.invalidate()
        ticker = nil
        clearTextLayers()
        [light, plane].forEach { $0.view.removeFromSuperview() }
        setIconHidden(false)
        editor?.caretColor = originalCaretColor
        hiddenCaretIndicators.restore()
    }

    private func hideCaretIndicators() {
        editor?.hideCaretIndicators(into: hiddenCaretIndicators)
    }

    private func clearTextLayers() {
        let length = editor?.editorString.utf16.count ?? 0
        for word in words {
            let range = NSIntersectionRange(word.range, NSRange(location: 0, length: length))
            if range.length > 0 {
                editor?.clearEffectColor(forCharacterRange: range)
            }
        }
        words.removeAll()
        dissolvedText = nil
    }

    private func step() {
        guard originalCaretColor != nil, let field else { return }
        hideCaretIndicators()
        let now = PlatformClock.now
        let reveal = revealStart.map { now - $0 }
        Platform.current.compositor.batch(animated: false) {
            place(light, field.frame, [.double(Double(field.layer?.cornerRadius ?? 20))])
            if let rect = sendRect() { place(plane, rect) }
            if let reveal {
                if reveal >= ChatAIRewriteMotion.revealDuration {
                    clearTextLayers()
                } else {
                    for (index, word) in words.enumerated() {
                        let progress = ChatAIRewriteMotion.wordProgress(index: index, count: words.count, elapsed: reveal)
                        word.ghost.opacity = sqrt(progress)
                        word.ghost.tintOpacity = 1 - ChatAIRewriteMotion.ease((progress - 0.20) / 0.80)
                        word.ghost.blurRadius = 5 * (1 - progress)
                    }
                }
            }
        }
    }

    private func place(_ screen: LoomEmbeddedScreen, _ rect: NSRect, _ extra: [Value] = []) {
        let frame = rect.insetBy(dx: -24, dy: -24)
        guard screen.view.frame != frame else { return }
        screen.view.frame = frame
        _ = screen.handle("resize", [.double(frame.width), .double(frame.height)] + extra)
    }
}
