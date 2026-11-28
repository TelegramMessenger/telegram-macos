import AppKit
import DictatorSetup
import HarnessCore

struct AISetupSnippets: Equatable {
    let executable: String
    let claudeCode: String
    let mcpServers: String
    let doctor: String

    init(executable: String) {
        self.executable = executable
        claudeCode = DictatorGuide.claudeCommand(executable: executable)
        mcpServers = DictatorGuide.mcpServersJSON(executable: executable)
        doctor = DictatorBundle.doctorCommand(executable: executable)
    }

    static var current: AISetupSnippets {
        return AISetupSnippets(executable: DictatorBundle.executable(appBundle: Bundle.main.bundleURL, executableDirectory: Bundle.main.executableURL?.deletingLastPathComponent()))
    }

    var guide: String {
        return DictatorGuide.text(executable: executable)
    }
}

extension HomeSettingsPage {
    @MainActor
    static func aiSetup(_ entries: inout SettingsEntries, _ state: HomePageState, _ done: Bool, _ invalidate: @escaping () -> Void) {
        let snippets = AISetupSnippets.current
        let copied = state.copiedAISetup
        let copy: (String, String) -> SettingsAccessory = { id, text in
            let title = copied == id ? L10n.tr("dictationHUD.copied") : L10n.tr("computerPage.copy") //TODOLANG
            return .button(title, destructive: false, enabled: true, {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                state.copiedAISetup = id
                invalidate()
            })
        }
        let header = SettingsRowSpec("aiSetup", snippets.executable, icon: ("sparkles", SettingsColors.violet), title: L10n.tr("homePage.set.up.with.an.ai.agent"), subtitle: L10n.tr("homePage.claude.code.claude.desktop.chatgpt.or.codex.can"), titleLines: 0) //TODOLANG
        let claude = SettingsRowSpec("aiSetup.claude", [snippets.claudeCode, copied == "claude"] as [AnyHashable], title: L10n.tr("homePage.add.to.claude.code"), subtitle: snippets.claudeCode, accessory: copy("claude", snippets.claudeCode)) //TODOLANG
        let mcp = SettingsRowSpec("aiSetup.mcp", [snippets.mcpServers, copied == "mcp"] as [AnyHashable], title: L10n.tr("homePage.add.to.claude.desktop.chatgpt.or.another"), subtitle: L10n.tr("homePage.an.mcpservers.entry.for.the.app.s.settings"), accessory: copy("mcp", snippets.mcpServers)) //TODOLANG
        let doctor = SettingsRowSpec("aiSetup.doctor", [snippets.doctor, copied == "doctor"] as [AnyHashable], title: L10n.tr("homePage.check.the.setup.in.terminal"), subtitle: snippets.doctor, accessory: copy("doctor", snippets.doctor)) //TODOLANG
        let guide = SettingsRowSpec("aiSetup.guide", [snippets.executable, copied == "guide"] as [AnyHashable], title: L10n.tr("homePage.instructions.for.the.agent"), subtitle: L10n.tr("homePage.what.to.do.in.which.order.what.needs"), accessory: copy("guide", snippets.guide)) //TODOLANG
        entries.gap("aiSetupGap", 12)
        entries.section("aiSetup", [header, claude, mcp, doctor, guide], summary: L10n.tr("homePage.let.an.ai.agent.set.up.and.check"), opensByDefault: !done, invalidate) //TODOLANG
    }
}
