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

    private weak var composer: ChatInputSendProvider?
    private weak var editor: InputEditingSession?
    private var ticker: LoomFrameLink?
    private let start = PlatformClock.now
    private var revealStart: TimeInterval?
    private var words: [Word] = []
    private var originalCaretColor: PlatformColor?
    private let hiddenCaretIndicators = EditorHiddenCaretIndicators()
    private let wordTint: PlatformColor
    private var dissolvedText: LoomTextGhost?

    init?(composer: ChatInputSendProvider, editor: InputEditingSession) {
        let dark = editor.isEditorDark
        guard editor.editorWindow != nil, composer.rewrite("start", at: start, dark: dark) else { return nil }
        self.composer = composer
        self.editor = editor
        wordTint = dark ? PlatformColor(red: 0.18, green: 0.63, blue: 1, alpha: 1)
                        : PlatformColor(red: 0.05, green: 0.39, blue: 0.87, alpha: 1)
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
            composer?.rewrite("reveal", at: now)
            step()
        }
        guard let editor else { return }
        editor.ensureTextLayout()
        let visible = editor.visibleEditorRect
        let visibleText = editor.characterRange(intersecting: visible)
        for wordRange in ChatAIRewriteMotion.wordRanges(in: editor.editorString, within: visibleText, limit: 160) {
            for line in editor.lineTextRects(forCharacterRange: wordRange) {
                let rect = line.rect.insetBy(dx: -4, dy: -3).integral
                guard rect.intersects(visible), let ghost = editor.ghost(of: line.range, in: rect, tint: wordTint, blurs: true) else { continue }
                ghost.opacity = 0
                ghost.blurRadius = 5
                editor.attach(ghost, below: dissolvedText)
                words.append(Word(range: line.range, ghost: ghost))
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
        composer?.rewrite("end")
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
        guard originalCaretColor != nil else { return }
        hideCaretIndicators()
        guard let revealStart else { return }
        let reveal = PlatformClock.now - revealStart
        guard reveal < ChatAIRewriteMotion.revealDuration else { return clearTextLayers() }
        Platform.current.compositor.batch(animated: false) {
            for (index, word) in words.enumerated() {
                let progress = ChatAIRewriteMotion.wordProgress(index: index, count: words.count, elapsed: reveal)
                word.ghost.opacity = sqrt(progress)
                word.ghost.tintOpacity = 1 - ChatAIRewriteMotion.ease((progress - 0.20) / 0.80)
                word.ghost.blurRadius = 5 * (1 - progress)
            }
        }
    }
}
