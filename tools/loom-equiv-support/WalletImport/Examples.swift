import LoomCore
import LoomTelegram
@testable import WalletImportFixture

func walletImportExamples() -> [ScreenExample] {
    let verify = WalletImportMode.verify([], keyRotation: false)
    let empty = Array(repeating: "", count: 12)
    let filled = Array(repeating: "sample", count: 12)
    let long = FixtureDomain.strings[2]
    let rtl = FixtureDomain.strings[3]
    func example(_ name: String, _ mode: WalletImportMode, _ words: [String], indices: [Int] = [],
                 clipboard: Bool = false, suggestions: WalletWordSuggestions? = nil, mismatches: Set<Int> = [],
                 phase: WalletContext.Phase = .empty, busy: Bool = false, importing: Bool = false, completed: Bool = false,
                 fieldKey: [Value] = ["tab", "word_0", false], visible: Bool = true) -> ScreenExample {
        var state = ImportFixture.state(words: words, indices: indices.isEmpty ? Array(words.indices) : indices)
        state.hasPasteboardText = clipboard
        state.suggestions = suggestions
        state.mismatchedIndices = mismatches
        state.isImporting = importing
        let fixture = ImportFixture(mode: mode, verificationIndices: indices, walletState: .init(phase: phase, activeOperation: busy ? true : nil),
                                    stateValue: .init(value: state), didCompleteVerification: .init(value: completed))
        return ScreenExample(name: name, state: [
            "rootBox": .record(["width": 320, "height": 640]), "activeRow": .record(["rootY": visible ? 120 : 700, "height": 40]),
        ], functions: [
            "walletImport.state": fixture.currentRecord(), "walletImport.clipboardIsPhrase": .bool(clipboard),
        ], events: [
            "fieldKey": fieldKey, "paste": [fieldKey[1], ""], "wordInput": [0], "primary": [], "close": [],
        ], labeledTapParents: ["word_count_row"], observedSlots: ["button"])
    }
    return [
        ScreenExample(name: "before-source", observedSlots: ["button"]) { _ in
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("walletImport.state") { _, _, _ in {} }
            return libraries
        },
        example("empty-no-clipboard", .importWallet, empty, fieldKey: ["delete", "unknown", false]),
        example("empty-clipboard", .importWallet, empty, clipboard: true, fieldKey: ["delete", "word_1", false]),
        example("one-chip", .enterRecoveryPhrase, ["s"] + Array(empty.dropFirst()), clipboard: true,
                suggestions: .init(index: 0, words: ["sample"])),
        example("empty-suggestions", .enterRecoveryPhrase, filled, suggestions: .init(index: 0, words: []), phase: .wallet),
        example("twenty-four", .enableBackup(expectedAddress: long), filled + filled, phase: .failed),
        example("restoring", .importWallet, filled, phase: .restoring),
        example("creating", .enterRecoveryPhrase, filled, phase: .creating),
        example("busy", .enableBackup(expectedAddress: rtl), filled, busy: true),
        example("importing", .importWallet, filled, importing: true),
        example("unrecognized", .importWallet, [rtl] + Array(filled.dropFirst()), clipboard: true,
                suggestions: .init(index: 0, words: [], isInvalid: true)),
        example("blank-entry", .importWallet, [" \n"] + Array(filled.dropFirst()), clipboard: true),
        example("verify-empty", verify, [], clipboard: true),
        example("verify-one-blank", verify, [" \t"], indices: [0], clipboard: true),
        example("verify-two", verify, ["", "sample"], indices: [1, 7], clipboard: true),
        example("verify-mismatches", verify, [long, rtl, " SAMPLE "], indices: [0, 12, 23], clipboard: true,
                suggestions: .init(index: 1, words: [rtl, "sample", long]), mismatches: [0, 2], phase: .creating,
                busy: true, importing: true, fieldKey: ["tab", "word_1", false]),
        example("verify-complete", verify, ["sample"], indices: [5], suggestions: .init(index: 0, words: ["sample"]),
                completed: true, visible: false),
    ]
}
