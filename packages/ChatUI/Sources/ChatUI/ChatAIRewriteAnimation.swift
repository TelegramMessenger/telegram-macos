import AppKit
import QuartzCore
import LoomUI
import InputDataUI
import LoomAppKit; import ColorEquality; import FoundationUtils; import Colors
import ChatInputPanel
import InputTextView

final class ChatAIRewriteAnimation {
    private struct Word {
        let range: NSRange
        let layer: CALayer
        let tint: CALayer
        let blur: NSObject?
    }

    private weak var field: NSView?
    private let sendRect: () -> NSRect?
    private let setIconHidden: (Bool) -> Void
    private weak var editor: InputEditingSession?
    private let light: ChatAIRewriteLight
    private let plane: ChatAIRewritePlane
    private var ticker: LoomFrameLink?
    private let start = CACurrentMediaTime()
    private var revealStart: CFTimeInterval?
    private var words: [Word] = []
    private var originalCaretColor: NSColor?
    private let hiddenCaretIndicators = EditorHiddenCaretIndicators()
    private let wordTint: NSColor
    private var dissolvedText: CALayer?

    init?(field: NSView, send anchor: ChatInputSendAnchor, editor: InputEditingSession) {
        let icon = anchor.icon
        guard let fieldLayer = field.layer, let fieldParent = fieldLayer.superlayer,
              let buttonLayer = anchor.screen.presenter?.view.layer, let window = editor.editorWindow else {
            return nil
        }
        self.field = field
        self.sendRect = anchor.rect
        self.setIconHidden = anchor.setIconHidden
        self.editor = editor
        let appearance = editor.editorEffectiveAppearance
        let dark: Bool
        if #available(macOS 10.14, *) {
            dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        } else {
            dark = appearance.name == .vibrantDark
        }
        light = ChatAIRewriteLight(dark: dark)
        wordTint = dark ? NSColor(srgbRed: 0.18, green: 0.63, blue: 1, alpha: 1)
                        : NSColor(srgbRed: 0.05, green: 0.39, blue: 0.87, alpha: 1)
        plane = ChatAIRewritePlane(image: icon, scale: window.backingScaleFactor)
        fieldParent.insertSublayer(light.layer, below: fieldLayer)
        buttonLayer.addSublayer(plane.layer)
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
        max(0, ChatAIRewriteMotion.minimumProcessing - (CACurrentMediaTime() - start))
    }

    func dissolveDraft() {
        guard let editor, let parent = editor.effectHostLayer else { return }
        let visible = editor.visibleEditorRect
        guard let image = image(in: visible, draw: { editor.drawText(visibleIn: visible) }) else { return }
        let layer = CALayer()
        layer.contents = image
        layer.frame = visible
        parent.addSublayer(layer)
        dissolvedText = layer
        LoomHostMotion.host.play("dissolve", [], [.play("dissolve", on: layer, flippedParent: editor.isEditorFlipped)])
        layer.opacity = 0
    }

    func revealWords() {
        defer {
            revealStart = CACurrentMediaTime()
            step()
        }
        guard let editor, let parent = editor.effectHostLayer else { return }
        editor.ensureTextLayout()
        let visible = editor.visibleEditorRect
        guard let visibleText = editor.characterRange(intersecting: visible) else { return }
        for wordRange in ChatAIRewriteMotion.wordRanges(in: editor.editorString, within: visibleText, limit: 160) {
            for line in editor.lineTextRects(forCharacterRange: wordRange) {
                let rect = line.rect.insetBy(dx: -4, dy: -3).integral
                guard rect.intersects(visible), let image = image(in: rect, draw: { editor.drawText(characterRange: line.characterRange, relativeTo: rect) }) else { continue }
                let layer = CALayer()
                layer.frame = rect
                layer.contents = image
                layer.opacity = 0

                let mask = CALayer()
                mask.frame = layer.bounds
                mask.contents = image
                let tint = CALayer()
                tint.frame = layer.bounds
                tint.backgroundColor = wordTint.cgColor
                tint.mask = mask
                layer.addSublayer(tint)

                let blur = LoomVariableBlur.filter("gaussianBlur")
                if let blur {
                    blur.setValue(5.0, forKey: "inputRadius")
                    layer.filters = [blur]
                }
                parent.insertSublayer(layer, below: dissolvedText)
                words.append(Word(range: line.characterRange, layer: layer, tint: tint, blur: blur))
            }
        }
        for word in words {
            editor.setEffectColor(NSColor.clear, forCharacterRange: word.range)
        }
    }

    func stop() {
        guard let originalCaretColor else { return }
        self.originalCaretColor = nil
        ticker?.invalidate()
        ticker = nil
        clearTextLayers()
        light.layer.removeFromSuperlayer()
        plane.layer.removeFromSuperlayer()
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
            word.layer.removeFromSuperlayer()
        }
        words.removeAll()
        dissolvedText?.removeFromSuperlayer()
        dissolvedText = nil
    }

    private func step() {
        guard originalCaretColor != nil, let field else { return }
        hideCaretIndicators()
        let now = CACurrentMediaTime()
        let elapsed = now - start
        let reveal = revealStart.map { now - $0 }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        light.update(frame: field.frame, cornerRadius: field.layer?.cornerRadius ?? 20, elapsed: elapsed, revealElapsed: reveal)
        if let rect = sendRect() {
            plane.update(frame: rect, elapsed: elapsed, revealElapsed: reveal)
        }
        if let reveal {
            if reveal >= ChatAIRewriteMotion.revealDuration {
                clearTextLayers()
            } else {
                for (index, word) in words.enumerated() {
                    let progress = ChatAIRewriteMotion.wordProgress(index: index, count: words.count, elapsed: reveal)
                    word.layer.opacity = Float(sqrt(progress))
                    word.tint.opacity = Float(1 - ChatAIRewriteMotion.ease((progress - 0.20) / 0.80))
                    if word.blur != nil {
                        word.layer.setValue(5.0 * (1 - progress), forKeyPath: "filters.gaussianBlur.inputRadius")
                    }
                }
            }
        }
        CATransaction.commit()
    }

    private func image(in rect: NSRect, draw: () -> Void) -> CGImage? {
        guard let editor else { return nil }
        return LoomRaster.image(in: CGRect(origin: .zero, size: rect.size), scale: editor.editorWindow?.backingScaleFactor ?? 2) { context in
            ChatDictationTextEffect.drawGlyphs(in: context, flipped: true, draw)
        }
    }
}
