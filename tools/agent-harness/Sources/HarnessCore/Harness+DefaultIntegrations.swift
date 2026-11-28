import Foundation

extension Harness {
    func installDefaultIntegrations() {
        let config = (try? loadConfig()) ?? .default
        guard config.internet, !isLockdown, telegramBot?.miniAppAccess != nil else {
            return
        }
        let pending = integrations.pendingDefaults()
        guard !pending.isEmpty else {
            return
        }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self, self.widgetRunner.waitForReconnect() else {
                return
            }
            for plugin in pending {
                self.journal.log("integrations", "installing \(plugin.id) by default for the paired Telegram bot")
                if case let .failure(error) = self.installIntegration(id: plugin.id) {
                    self.journal.log("integrations", "the default plugin \(plugin.id) didn't install (\(error.message)); it is tried again on the next start")
                }
            }
        }
    }
}
