import Foundation

extension Harness {
    func makeServerlessProxy() -> ServerlessDeployProxy {
        let consent = TelegramBotServerlessConsent(url: paths.root.appendingPathComponent(TelegramBotServerlessConsent.fileName), journal: journal)
        let proxy = ServerlessDeployProxy(journal: journal)
        proxy.token = { [weak self] in self?.vault.values["TGCLOUD_TOKEN"] }
        proxy.access = { [weak self] in self?.telegramBot?.miniAppAccess }
        proxy.consented = { access in consent.isConfirmed(TelegramBotServerlessConsent.key(access)) }
        proxy.secrets = { [weak self] in self?.vault.values ?? [:] }
        proxy.confirm = { [weak self] title, text in self?.confirmMacScript(MacConfirmation(script: "harness", title: title, text: text)) ?? false }
        proxy.afterDeploy = { [weak self] in
            DispatchQueue.global(qos: .utility).async {
                self?.reclaimAfterDeploy(consent: consent)
            }
        }
        return proxy
    }

    func reclaimAfterDeploy(consent: TelegramBotServerlessConsent) {
        for delay in [1.0, 3.0, 8.0] {
            Thread.sleep(forTimeInterval: delay)
            guard let bot = telegramBot, bot.status.enabled, let access = bot.miniAppAccess, consent.isConfirmed(TelegramBotServerlessConsent.key(access)) else {
                return
            }
            guard case let .success(info) = access.api.getWebhookInfo(), let host = info.host else {
                continue
            }
            guard TelegramBotMiniApp.isServerless(host: host) else {
                return
            }
            if case .success = access.api.deleteWebhook() {
                journal.log("telegram-bot", TelegramBotMiniApp.reclaimNote(info))
                bot.retryNow()
            }
            return
        }
    }
}
