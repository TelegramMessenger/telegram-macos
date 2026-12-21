import Foundation

@available(macOS 12, *)
extension DocumentCanvasSession {
    func forEachCodeBox(_ body: (CodeBlockBox) -> Void) {
        let _: Void? = root.firstResultInTree { _, _, box in
            if let code = box as? CodeBlockBox { body(code) }
            return nil
        }
    }

    func scheduleSyntaxHighlightPass() {
        guard syntaxHighlighter != nil else { return }
        pendingSyntaxHighlightWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.pendingSyntaxHighlightWork = nil
            self?.runSyntaxHighlightPass()
        }
        pendingSyntaxHighlightWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + syntaxHighlightDebounceInterval, execute: work)
    }

    func runSyntaxHighlightPass() {
        guard let provider = syntaxHighlighter else { return }
        let paletteToken = syntaxHighlightPaletteToken

        var live: Set<CodeHighlightSpec> = []
        forEachCodeBox { box in
            guard let language = richTextNormalizedCodeLanguage(box.languageLayout.attributedString.string) else { return }
            let text = box.layout.attributedString.string
            guard !text.isEmpty else { return }
            live.insert(CodeHighlightSpec(language: language, text: text))
        }

        syntaxHighlightCache = syntaxHighlightCache.filter { live.contains($0.key) }
        inFlightSyntaxHighlightSpecs = inFlightSyntaxHighlightSpecs.filter { live.contains($0.key) }

        applySyntaxHighlightsToBoxes()

        for spec in live where syntaxHighlightCache[spec]?.paletteToken != paletteToken
                            && inFlightSyntaxHighlightSpecs[spec] != paletteToken {
            inFlightSyntaxHighlightSpecs[spec] = paletteToken
            provider(spec.language, spec.text) { [weak self] tokens in
                guard let self else { return }
                if self.inFlightSyntaxHighlightSpecs[spec] == paletteToken {
                    self.inFlightSyntaxHighlightSpecs[spec] = nil
                }
                guard paletteToken == self.syntaxHighlightPaletteToken, let tokens else { return }
                self.syntaxHighlightCache[spec] = CachedSyntaxHighlight(paletteToken: paletteToken, tokens: tokens)
                self.applySyntaxHighlightsToBoxes()
            }
        }
    }

    func applySyntaxHighlightsToBoxes() {
        forEachCodeBox { box in
            let language = richTextNormalizedCodeLanguage(box.languageLayout.attributedString.string)
            let text = box.layout.attributedString.string
            let tokens = language.flatMap { syntaxHighlightCache[CodeHighlightSpec(language: $0, text: text)]?.tokens } ?? []
            guard box.applySyntaxHighlight(tokens) else { return }
            needsDisplay = true
            codeHighlightRepaintCount += 1
        }
    }

    func reapplyCachedSyntaxHighlights() {
        guard !syntaxHighlightCache.isEmpty else { return }
        applySyntaxHighlightsToBoxes()
    }
}
