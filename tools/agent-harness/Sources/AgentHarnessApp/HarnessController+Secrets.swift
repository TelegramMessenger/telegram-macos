import Foundation
import HarnessCore

@MainActor
extension HarnessController {
    func refreshRememberedAnswers() {
        rememberedAnswers = harness?.rememberedAnswers.all ?? []
    }

    func forgetRememberedAnswer(_ key: String) {
        harness?.rememberedAnswers.forget(key)
        refreshRememberedAnswers()
    }

    func refreshSecrets() {
        guard let vault = harness?.vault else { return }
        secretNames = vault.names
        secretRequests = vault.requests
    }

    func saveSecret(name: String, value: String) -> Bool {
        do {
            try harness?.vault.set(name.trimmingCharacters(in: .whitespaces).uppercased(), value: value)
            refreshSecrets()
            message = L10n.tr("harnessController.Secrets.saved.the.agent.can.use.it.now", L10n.argument(name.uppercased()))
            return true
        } catch {
            message = HarnessMessage.text(error)
            return false
        }
    }

    func removeSecret(_ name: String) {
        try? harness?.vault.remove(name)
        refreshSecrets()
    }

    func dismissSecretRequest(_ name: String) {
        harness?.vault.dismiss(name)
        refreshSecrets()
    }
}
