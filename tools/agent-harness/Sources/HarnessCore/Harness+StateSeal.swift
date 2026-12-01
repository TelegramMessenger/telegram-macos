import Foundation

extension Harness {
    public var activeSeal: StateSeal? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return activeSealValue
    }

    public func makeStateSeal() -> StateSeal {
        return StateSeal(secrets: secrets, directory: paths.root.appendingPathComponent("seals", isDirectory: true), journal: journal)
    }

    public func startSealing(_ seal: StateSeal? = nil) {
        guard activeSeal == nil else { return }
        let seal = seal ?? makeStateSeal()
        let telegram = paths.telegramPermissions
        let mac = paths.macPermissions
        let config = paths.config
        seal.register(TelegramPermissions.self, url: telegram) { (try? TelegramPermissions.loadUnsealed(from: telegram)) ?? TelegramPermissions().strictest() }
        seal.register(MacPermissions.self, url: mac) { (try? MacPermissions.loadUnsealed(from: mac)) ?? MacPermissions().strictest() }
        seal.register(ConfigGuards.self, url: config) {
            guard let loaded = try? HarnessConfig.load(from: config) else {
                return ConfigGuards(HarnessConfig.default).strictest()
            }
            return ConfigGuards(loaded)
        }
        seal.onRejected = { [weak self] file, aside in
            self?.incidents.report(CoreL10n.tr("notice.a.settings.file.was.changed.outside.dictator"), CoreL10n.tr("notice.in.what.would.let.the.agent.do.more.without", CoreL10n.argument(file), CoreL10n.argument(aside ?? file))) //TODOLANG
        }
        if !seal.wasSealedBefore, let current = try? loadConfig(), !current.providerConfigured, hasModelKey || current.showsConfiguredProvider {
            _ = try? changeConfig { $0.providerConfigured = true }
        }
        seal.migrate()
        restoreSetupLimits(seal)
        stateLock.lock()
        activeSealValue = seal
        lockdownValue = nil
        stateLock.unlock()
        StateSeal.current = seal
        configLock.lock()
        configCache = nil
        configLock.unlock()
    }

    func restoreSetupLimits(_ seal: StateSeal) {
        if let stored = seal.extra("pairingDeclines"), let count = (stored["count"] as? NSNumber)?.intValue, let last = (stored["last"] as? NSNumber)?.doubleValue {
            stateLock.lock()
            pairingDeclinesValue = count
            pairingDeclinedAtValue = Date(timeIntervalSince1970: last)
            stateLock.unlock()
        }
        SetupPromptLimiter.shared.restore(seal.extra("prompts") ?? [:])
        SetupPromptLimiter.shared.persist = { [weak seal] state in
            seal?.setExtra("prompts", state)
        }
    }

    func watchForeignKeychainItems() {
        SecretStore.onForeignItem = { [weak self] service, account in
            guard let self else { return }
            self.journal.log("keychain", "the Keychain item \(service) / \(account) doesn't trust Dictator; it is left alone and Dictator uses a new item instead")
            self.incidents.report(CoreL10n.tr("notice.a.keychain.item.was.made.by.another.app"), CoreL10n.tr("notice.dictator.left.it.alone.and.uses.a.new", CoreL10n.argument(service), CoreL10n.argument(account))) //TODOLANG
        }
    }

    public func stopSealing() {
        stateLock.lock()
        let seal = activeSealValue
        activeSealValue = nil
        stateLock.unlock()
        if let seal, StateSeal.current === seal {
            StateSeal.current = nil
        }
        configLock.lock()
        configCache = nil
        configLock.unlock()
    }
}
