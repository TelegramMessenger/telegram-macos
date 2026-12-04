def fixture_sources(repo, source, files, destination):
    code = (source / files[0]).read_text()
    options_start = "        private func buildOptionsList()"
    options_end = "        func makeCraftingData()"
    options = code[code.index(options_start):code.index(options_end)] if options_start in code else ""
    state_end = code.index("            let hasToggle: Bool", code.index("            let tableValue ="))
    state_start = code.find("            let wearTitle: String", code.index("            let tableValue ="), state_end)
    wear = code[state_start:state_end] if state_start >= 0 else ""
    fields = [line for line in code.splitlines() if line.startswith(('                "wearTitle":', '                "wearInfo":', '                "options":'))]
    destination.mkdir(exist_ok=True)
    result = destination / "NftGiftFixture.swift"
    result.write_text("""import LoomCore

struct NftState {
    struct Gift { let title: String; let number: Int }
    enum Source {
        case previewWear(Int, Gift), other
        var isCrafting: Bool { false }
    }
    let source: Source
    let isPreview: Bool
    let converted: Bool
}
struct NftFixture {
    let state: NftState
    func record(mode: String, giftName: String) -> Value {
""" + wear + """
            return .record([
                "ready": true, "mode": .string(mode), "converted": .bool(state.converted), "analytics": "gift",
                "header": ["height": 200, "titleSpans": [], "wearTooltip": .string(giftName), "actions": [], "menuItems": []],
                "table": ["rows": [], "leftWidth": 60],
""" + "\n".join(fields) + """
            ])
    }
""" + options + "}\n")
    return [result, source / "Strings+StarsUI.swift"]
