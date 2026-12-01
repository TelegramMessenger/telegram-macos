import AppKit
import HarnessCore

@MainActor
extension HarnessController {
    func refreshClaudeCode() {
        Task.detached {
            let status = ClaudeCodeRunner.status()
            await MainActor.run {
                self.claudeCodeStatus = status
            }
        }
        refreshMCP()
    }

    func updateClaudeCode(_ change: (inout ClaudeCodeSettings) -> Void) {
        guard let runner = harness?.macMCP.claudeCode else { return }
        var settings = runner.settings
        change(&settings)
        runner.save(settings)
        claudeCodeSettings = runner.settings
    }

    func signInClaudeCode() {
        guard let binary = ClaudeCodeRunner.binary() else {
            NSWorkspace.shared.open(URL(string: "https://claude.com/claude-code")!)
            return
        }
        let command = "'\(binary)' auth login"
        let script = "tell application \"Terminal\"\nactivate\ndo script \"\(command)\"\nend tell"
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
        if error != nil {
            message = L10n.tr("harnessController.ClaudeCode.open.terminal.and.run.auth.login", L10n.argument(binary))
        }
        Task { @MainActor in
            for _ in 0 ..< 60 {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                let status = await Task.detached { ClaudeCodeRunner.status() }.value
                self.claudeCodeStatus = status
                if status.loggedIn {
                    self.message = L10n.tr("harnessController.ClaudeCode.claude.code.is.signed.in.coding.tasks.on")
                    return
                }
            }
        }
    }

    func stopClaudeCode(_ id: Int) {
        harness?.macMCP.claudeCode.stop(id)
        refreshMCP()
    }

    func addClaudeCodeFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.tr("dictationOnboardingView.allow")
        panel.message = L10n.tr("harnessController.ClaudeCode.choose.a.project.folder.claude.code.may.work")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        updateClaudeCode { $0.folders.append(url.path) }
    }
}
