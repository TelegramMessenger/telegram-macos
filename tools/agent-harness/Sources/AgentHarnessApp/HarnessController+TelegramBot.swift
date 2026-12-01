import AppKit
import HarnessCore

@MainActor
extension HarnessController {
    func startTelegramBot() {
        guard let bot = harness?.telegramBot else { return }
        bot.onChange = { [weak self] in
            Task { @MainActor in self?.refreshTelegramBot() }
        }
        DispatchQueue.global(qos: .utility).async {
            bot.startIfEnabled()
        }
    }

    func refreshTelegramBot() {
        guard let status = harness?.telegramBot.status, status != telegramBot else { return }
        telegramBot = status
    }

    func saveTelegramBotToken(_ token: String) -> Bool {
        guard let bot = harness?.telegramBot else { return false }
        switch bot.setToken(token) {
        case .success:
            refreshTelegramBot()
            message = telegramBot.enabled ? L10n.tr("harnessController.TelegramBot.token.saved.the.bot.is.connecting") : L10n.tr("harnessController.TelegramBot.token.saved.turn.the.bot.on.to.connect") //TODOLANG
            return true
        case let .failure(error):
            message = error.localizedMessage
            return false
        }
    }

    func removeTelegramBotToken() {
        harness?.telegramBot.removeToken()
        refreshTelegramBot()
    }

    func setTelegramBotEnabled(_ enabled: Bool) {
        harness?.telegramBot.setEnabled(enabled)
        refreshTelegramBot()
    }

    func beginTelegramBotPairing() {
        guard let bot = harness?.telegramBot else { return }
        if case let .failure(error) = bot.beginPairing() {
            message = error.localizedMessage
        }
        refreshTelegramBot()
    }

    func cancelTelegramBotPairing() {
        harness?.telegramBot.cancelPairing()
        refreshTelegramBot()
    }

    func refreshTelegramBotIdentity() {
        harness?.telegramBot.refreshIdentity()
    }

    func openTelegramLink(_ link: String) {
        guard let url = URL(string: link), url.scheme == "https", url.host == "t.me" else { return }
        NSWorkspace.shared.open(url)
    }

    func unpairTelegramBot() {
        harness?.telegramBot.unpair()
        refreshTelegramBot()
    }
}
